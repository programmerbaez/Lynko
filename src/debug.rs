use std::{
    ffi::c_char,
    io::{self, BufRead, BufReader, Read, Write},
    net::{Shutdown, TcpListener, TcpStream},
    sync::{
        atomic::{AtomicBool,Ordering},
        mpsc::{self, Receiver, Sender},
        Mutex,
    },
    thread::{self,JoinHandle},
    time::Duration,
};
static CHANNEL: Mutex<Option<Sender<String>>> = Mutex::new(None);
static STOP: AtomicBool = AtomicBool::new(false);
static SOCKET: Mutex<Option<TcpStream>> = Mutex::new(None);
static SERVER: Mutex<Option<JoinHandle<()>>> = Mutex::new(None);
static VIEW: Mutex<String> = Mutex::new(String::new());
fn show(s: &str) {
    let mut v = VIEW.lock().unwrap();
    if v.len() > 160000 {
        v.clear()
    }
    v.push_str(s);
    v.push('\n');
}
fn packet(input: &mut BufReader<TcpStream>) -> io::Result<String> {
    let mut n = vec![];
    input.by_ref().take(10).read_until(0, &mut n)?;
    let err = || io::Error::new(io::ErrorKind::InvalidData, "Trama DBGp inválida");
    if n.pop() != Some(0) {
        return Err(err());
    }
    let len = String::from_utf8_lossy(&n)
        .parse::<usize>()
        .map_err(|_| err())?;
    if len > 1048576 {
        return Err(err());
    }
    let mut bytes = vec![0; len + 1];
    input.read_exact(&mut bytes)?;
    if bytes.pop() != Some(0) {
        return Err(err());
    }
    Ok(String::from_utf8_lossy(&bytes).replace("><", ">\n<"))
}
fn session(mut socket: TcpStream, rx: Receiver<String>) -> io::Result<()> {
    socket.set_read_timeout(Some(Duration::from_secs(120)))?;
    let mut input = BufReader::new(socket.try_clone()?);
    show(&packet(&mut input)?);
    for id in 1.. {
        let action = rx
            .recv_timeout(Duration::from_secs(300))
            .unwrap_or_else(|_| "detach".into());
        let (cmd, opts) = action.split_once(' ').unwrap_or((&action, ""));
        write!(socket, "{cmd} -i {id}")?;
        if !opts.is_empty() {
            write!(socket, " {opts}")?;
        }
        socket.write_all(&[0])?;
        let answer = packet(&mut input)?;
        show(&answer);
        if cmd == "detach"
            || answer.contains("status=\"stopping\"")
            || answer.contains("status=\"stopped\"")
        {
            break;
        }
    }
    Ok(())
}
#[no_mangle]
pub unsafe extern "C" fn debug_action(p: *const c_char) -> *mut c_char {
    let a = super::arg(p);
    if a == "view" {
        return std::ffi::CString::new(VIEW.lock().unwrap().replace('\0', ""))
            .unwrap()
            .into_raw();
    }
    if a == "clear" {
        VIEW.lock().unwrap().clear();
        return super::reply(Ok(()));
    }
    if a == "stop" {
        STOP.store(true,Ordering::SeqCst);
        if let Some(tx)=CHANNEL.lock().unwrap().as_ref() { let _=tx.send("detach".into()); }
        if let Some(socket)=SOCKET.lock().unwrap().as_ref() { let _=socket.shutdown(Shutdown::Both); }
        if let Some(handle)=SERVER.lock().unwrap().take() { let _=handle.join(); }
        return super::reply(Ok(()));
    }
    if a == "listen" {
        let listener = match TcpListener::bind("127.0.0.1:9003") {
            Ok(l) => l,
            Err(e) => return super::reply(Err(e.to_string())),
        };
        if let Err(e)=listener.set_nonblocking(true) { return super::reply(Err(e.to_string())); }
        STOP.store(false,Ordering::SeqCst);
        let handle=thread::spawn(move || {
            show("Esperando conexión en 127.0.0.1:9003");
            while !STOP.load(Ordering::SeqCst) {
                match listener.accept() {
                    Ok((socket,_)) => {
                        let cloned=match socket.try_clone() {
                            Ok(value)=>value,
                            Err(error)=>{ show(&error.to_string()); continue; }
                        };
                        let (tx,rx)=mpsc::channel();
                        *CHANNEL.lock().unwrap()=Some(tx);
                        *SOCKET.lock().unwrap()=Some(cloned);
                        if let Err(e)=session(socket,rx) { show(&e.to_string()); }
                        *CHANNEL.lock().unwrap()=None;
                        *SOCKET.lock().unwrap()=None;
                        show("Sesión terminada. Esperando conexión.");
                    }
                    Err(error) if error.kind()==io::ErrorKind::WouldBlock => thread::sleep(Duration::from_millis(75)),
                    Err(error) => { show(&error.to_string()); break; }
                }
            }
            show("Escucha DBGp detenida.");
        });
        *SERVER.lock().unwrap()=Some(handle);
        return super::reply(Ok(()));
    }
    if !matches!(
        a.as_str(),
        "run" | "step_into" | "step_over" | "step_out" | "stack_get" | "context_get" | "detach"
    ) && !a.starts_with("breakpoint_set -t line -f file:///")
    {
        return super::reply(Err("Acción desconocida".into()));
    }
    super::reply(
        CHANNEL
            .lock()
            .unwrap()
            .as_ref()
            .and_then(|tx| tx.send(a).ok())
            .ok_or_else(|| "No hay una sesión Xdebug conectada".into()),
    )
}
#[test]
fn interactive() {
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let mut c = TcpStream::connect(l.local_addr().unwrap()).unwrap();
    let (tx, rx) = mpsc::channel();
    let t = thread::spawn(move || session(l.accept().unwrap().0, rx).unwrap());
    c.write_all(b"7\0<init/>\0").unwrap();
    tx.send("step_over".into()).unwrap();
    tx.send("detach".into()).unwrap();
    let mut input = BufReader::new(c.try_clone().unwrap());
    for expected in ["step_over", "detach"] {
        let mut out = vec![];
        input.read_until(0, &mut out).unwrap();
        assert!(out.starts_with(expected.as_bytes()));
        c.write_all(b"5\0<ok/>\0").unwrap();
    }
    t.join().unwrap()
}

#[test]
#[ignore = "Requiere PHP con Xdebug habilitado"]
fn real_debug() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    listener.set_nonblocking(true).unwrap();
    let port = listener.local_addr().unwrap().port();
    let root = std::env::temp_dir().join(format!("lynko-{}.php", std::process::id()));
    std::fs::write(&root, "<?php\n$x = 42;\n$x++;\n").unwrap();
    let mut child =
        std::process::Command::new(std::env::var("LYNKO_PHP")
            .or_else(|_| std::env::var("FARO_PHP"))
            .unwrap_or_else(|_| "php".into()))
            .env("XDEBUG_MODE", "debug")
            .env("XDEBUG_TRIGGER", "Lynko")
            .args([
                "-d",
                "xdebug.start_with_request=trigger",
                "-d",
                "xdebug.client_host=127.0.0.1",
                "-d",
                &format!("xdebug.client_port={port}"),
            ])
            .arg(&root)
            .spawn()
            .unwrap();
    let socket = (0..100)
        .find_map(|_| {
            std::thread::sleep(Duration::from_millis(20));
            listener.accept().ok()
        })
        .expect("Xdebug no conectó")
        .0;
    socket.set_nonblocking(false).unwrap();
    let (tx, rx) = mpsc::channel();
    for cmd in [
        format!("breakpoint_set -t line -f file://{} -n 3", root.display()),
        "run".into(),
        "context_get".into(),
        "detach".into(),
    ] {
        tx.send(cmd).unwrap();
    }
    session(socket, rx).unwrap();
    assert!(child.wait().unwrap().success());
    std::fs::remove_file(root).unwrap();
    let text = VIEW.lock().unwrap().clone();
    assert!(
        text.contains("status=\"break\"")
            && text.contains("name=\"$x\"")
            && !text.contains("<error"),
        "{text}"
    );
}
