use std::{
    fs::{self, OpenOptions},
    io::{self, BufRead, BufReader, Read, Write},
    net::{TcpListener, TcpStream},
    path::{Path, PathBuf},
    sync::{atomic::{AtomicBool, AtomicUsize, Ordering}, Mutex},
    thread::{self, JoinHandle},
    time::{Duration, SystemTime, UNIX_EPOCH},
};
static ACTIVE: AtomicUsize = AtomicUsize::new(0);
static STOP: AtomicBool = AtomicBool::new(false);
static ID: AtomicUsize = AtomicUsize::new(0);
static SERVER: Mutex<Option<JoinHandle<()>>> = Mutex::new(None);
pub fn start(dir: PathBuf, port: u16) -> io::Result<()> {
    fs::create_dir_all(&dir)?;
    let listener = TcpListener::bind(("127.0.0.1", port))?;
    listener.set_nonblocking(true)?;
    STOP.store(false, Ordering::SeqCst);
    let handle = thread::spawn(move || {
        while !STOP.load(Ordering::SeqCst) {
            match listener.accept() {
                Ok((socket, _)) => {
                    if ACTIVE.load(Ordering::Relaxed) >= 12 {
                        continue;
                    }
                    ACTIVE.fetch_add(1, Ordering::Relaxed);
                    let folder = dir.clone();
                    thread::spawn(move || {
                        let _ = session(socket, &folder);
                        ACTIVE.fetch_sub(1, Ordering::Relaxed);
                    });
                }
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => {
                    thread::sleep(Duration::from_millis(50));
                }
                Err(_) => break,
            }
        }
    });
    *SERVER.lock().map_err(|_| io::Error::new(io::ErrorKind::Other,"SMTP manager lock poisoned"))? = Some(handle);
    Ok(())
}
pub fn stop() {
    STOP.store(true, Ordering::SeqCst);
    if let Ok(mut server) = SERVER.lock() {
        if let Some(handle) = server.take() { let _ = handle.join(); }
    }
}
pub fn healthy(port:u16) -> bool {
    let address = std::net::SocketAddr::from(([127,0,0,1],port));
    let Ok(mut stream) = TcpStream::connect_timeout(&address,Duration::from_millis(300)) else { return false; };
    if stream.set_read_timeout(Some(Duration::from_millis(300))).is_err() { return false; }
    let mut greeting=[0u8;64];
    matches!(stream.read(&mut greeting),Ok(n) if n>=3 && &greeting[..3]==b"220")
}
fn save(folder: &Path, data: &[u8], tag: &str) -> io::Result<()> {
    let name = format!(
        "{}-{}",
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos(),
        ID.fetch_add(1, Ordering::Relaxed)
    );
    let tmp = folder.join(format!("{name}.tmp"));
    let mut f = OpenOptions::new().create_new(true).write(true).open(&tmp)?;
    f.write_all(data)?;
    f.sync_all()?;
    fs::rename(tmp, folder.join(format!("{name}{tag}.eml")))
}
fn session(mut s: TcpStream, folder: &Path) -> io::Result<()> {
    s.set_read_timeout(Some(Duration::from_secs(45)))?;
    s.set_write_timeout(Some(Duration::from_secs(10)))?;
    let mut r = BufReader::new(s.try_clone()?);
    s.write_all(b"220 Lynko SMTP\r\n")?;
    let mut tag = String::new();
    let (mut from, mut to) = (false, false);
    loop {
        let mut line = vec![];
        if r.by_ref().take(8193).read_until(b'\n', &mut line)? == 0 || line.len() > 8192 {
            return Ok(());
        }
        let cmd = String::from_utf8_lossy(&line).trim().to_ascii_uppercase();
        let result = match cmd.as_str() {
            "QUIT" => return s.write_all(b"221 Bye\r\n"),
            "RSET" => {
                from = false;
                to = false;
                "250 OK"
            }
            "NOOP" => "250 OK",
            x if x.starts_with("EHLO ") || x.starts_with("HELO ") => {
                let host = x[5..].trim();
                tag.clear();
                if host.len() <= 120
                    && host.contains('.')
                    && host
                        .bytes()
                        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-'))
                {
                    tag = format!("--{}", host.to_ascii_lowercase());
                }
                from = false;
                to = false;
                "250-Lynko\r\n250-8BITMIME\r\n250 SIZE 10485760"
            }
            x if x.starts_with("MAIL FROM:") => {
                from = true;
                to = false;
                "250 OK"
            }
            x if x.starts_with("RCPT TO:") && from => {
                to = true;
                "250 OK"
            }
            "DATA" if to => {
                s.write_all(b"354 End with dot\r\n")?;
                let mut msg = Vec::new();
                loop {
                    line.clear();
                    if r.by_ref().take(10485762).read_until(b'\n', &mut line)? == 0 {
                        return Ok(());
                    }
                    if line == b".\r\n" || line == b".\n" {
                        break;
                    }
                    if msg.len() + line.len() > 10485760 {
                        return s.write_all(b"552 Too large\r\n");
                    }
                    msg.extend_from_slice(line.strip_prefix(b".").unwrap_or(&line));
                }
                from = false;
                to = false;
                if save(folder, &msg, &tag).is_ok() {
                    "250 Captured"
                } else {
                    "451 Storage error"
                }
            }
            _ => "503 Unsupported command or sequence",
        };
        write!(s, "{result}\r\n")?;
    }
}
#[test]
fn capture() {
    let dir = std::env::temp_dir().join(format!("lynko-test-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let mut c = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
    let folder = dir.clone();
    let t = thread::spawn(move || session(listener.accept().unwrap().0, &folder).unwrap());
    c.write_all(b"EHLO IE.test\r\nDATA\r\nMAIL FROM:<a@test>\r\nRCPT TO:<b@test>\r\nDATA\r\nSubject: Test\r\n\r\n..hello\r\n.\r\nQUIT\r\n").unwrap();
    let mut response = String::new();
    c.read_to_string(&mut response).unwrap();
    t.join().unwrap();
    assert!(response.contains("503") && response.contains("250 Captured"));
    let file = fs::read_dir(&dir).unwrap().next().unwrap().unwrap().path();
    assert!(file.to_string_lossy().ends_with("--ie.test.eml"));
    assert_eq!(
        fs::read_to_string(file).unwrap(),
        "Subject: Test\r\n\r\n.hello\r\n"
    );
    fs::remove_dir_all(dir).unwrap();
}
