mod debug;
mod process;
mod smtp;
use std::{
    ffi::{c_char, CStr, CString},
    fs::OpenOptions,
    net::TcpListener,
    path::Path,
    process::Command,
};
unsafe fn arg(p: *const c_char) -> String {
    CStr::from_ptr(p).to_string_lossy().into_owned()
}
fn reply(r: Result<(), String>) -> *mut c_char {
    CString::new(r.err().unwrap_or_default())
        .unwrap()
        .into_raw()
}
/// Libera una respuesta asignada por la biblioteca Lynko.
///
/// # Safety
/// `p` debe ser el puntero no nulo devuelto por una función FFI de Lynko
/// y no debe haberse liberado previamente.
#[no_mangle]
pub unsafe extern "C" fn release_reply(p: *mut c_char) {
    drop(CString::from_raw(p))
}
/// Inicia el servidor SMTP local.
///
/// # Safety
/// `dir` debe apuntar a una cadena C válida, terminada en NUL y legible.
#[no_mangle]
pub unsafe extern "C" fn mail_start(dir: *const c_char, port: u16) -> *mut c_char {
    reply(smtp::start(arg(dir).into(), port).map_err(|e| e.to_string()))
}
#[no_mangle]
pub extern "C" fn mail_stop() {
    smtp::stop();
}
#[no_mangle]
pub extern "C" fn mail_state(port:u16) -> bool {
    smtp::healthy(port)
}
fn launch(
    root: &str,
    php: &str,
    log: &str,
    port: u16,
    kind: i32,
    tools: &str,
) -> Result<(), String> {
    let dir = Path::new(root);
    if !dir.join("artisan").is_file() || !dir.join("public/index.php").is_file() {
        return Err("Elige la raíz Laravel con artisan y public/index.php".into());
    }
    if !dir.join("vendor/autoload.php").is_file() {
        return Err("Falta vendor/autoload.php. Ejecuta composer install en el proyecto.".into());
    }
    let mut c = Command::new(php);
    if kind & 2 != 0 {
        c.env("XDEBUG_MODE", "debug").args([
            "-d",
            "xdebug.start_with_request=trigger",
            "-d",
            "xdebug.client_host=127.0.0.1",
            "-d",
            "xdebug.client_port=9003",
            "-d",
            "xdebug.discover_client_host=0",
        ]);
    }
    if kind & 4 != 0 {
        c.env("LYNKO_AUTOLOAD", dir.join("vendor/autoload.php"))
            .env("LYNKO_DUMP", format!("{log}.dump"))
            .arg("-d")
            .arg(format!("auto_prepend_file={tools}/dumps.php"));
    }
    match kind & 1 {
        0 => {
            TcpListener::bind(("127.0.0.1", port))
                .map_err(|e| format!("Puerto {port} ocupado o inaccesible. {e}"))?;
            c.current_dir(dir.join("public"))
                .args(["-S", &format!("127.0.0.1:{port}")]);
            let router =
                dir.join("vendor/laravel/framework/src/Illuminate/Foundation/resources/server.php");
            if router.is_file() {
                c.arg(router);
            } else if dir.join("server.php").is_file() {
                c.arg(dir.join("server.php"));
            } else {
                return Err("No se encontró el router de Laravel".into());
            }
        }
        1 => {
            c.current_dir(dir)
                .args(["artisan", "queue:work", "--sleep=2", "--tries=1"]);
        }
        _ => return Err("Servicio desconocido".into()),
    }
    let f = OpenOptions::new()
        .create(true)
        .append(true)
        .open(log)
        .map_err(|e| e.to_string())?;
    c.stderr(f.try_clone().map_err(|e| e.to_string())?).stdout(f);
    process::spawn(
        c,
        format!("php:{root}:{port}:{kind}"),
        root.to_string(),
        php.to_string(),
        port,
        kind,
        log.to_string(),
        kind & 1 == 0,
    )
}
/// Inicia un trabajo de proyecto administrado por Lynko.
///
/// # Safety
/// `root`, `php`, `log` y `tools` deben apuntar a cadenas C válidas,
/// terminadas en NUL y legibles durante esta llamada.
#[no_mangle]
pub unsafe extern "C" fn run_job(
    root: *const c_char,
    php: *const c_char,
    log: *const c_char,
    port: u16,
    kind: i32,
    tools: *const c_char,
) -> *mut c_char {
    reply(launch(
        &arg(root),
        &arg(php),
        &arg(log),
        port,
        kind,
        &arg(tools),
    ))
}
#[no_mangle]
pub extern "C" fn job_state(port: u16, stop: bool) -> bool {
    if stop {
        return process::stop(port).unwrap_or_else(|_| process::is_alive(port));
    }
    process::state(port)
}
#[no_mangle]
pub extern "C" fn shutdown_jobs() -> *mut c_char {
    let errors = process::shutdown();
    CString::new(errors.join("\n")).unwrap_or_default().into_raw()
}
#[no_mangle]
pub extern "C" fn job_snapshot() -> *mut c_char {
    CString::new(process::snapshot()).unwrap_or_default().into_raw()
}
#[test]
fn worker_lifecycle() {
    let root = std::env::temp_dir().join(format!("lynko-{}", std::process::id()));
    for sub in ["public", "vendor"] {
        std::fs::create_dir_all(root.join(sub)).unwrap();
    }
    let path = root.to_str().unwrap();
    let log = root.join("test.log");
    assert!(launch(path, "/bin/sh", log.to_str().unwrap(), 30001, 1, "").is_err());
    for file in ["public/index.php", "vendor/autoload.php", "artisan"] {
        std::fs::write(root.join(file), "exec sleep 30").unwrap();
    }
    launch(path, "/bin/sh", log.to_str().unwrap(), 30001, 1, "").unwrap();
    assert!(job_state(30001, false));
    assert!(launch(path, "/bin/sh", log.to_str().unwrap(), 30001, 1, "").is_err());
    assert!(!job_state(30001, true));
    std::fs::remove_dir_all(root).unwrap();
}


#[test]
fn rejects_an_external_listener_on_the_project_port() {
    let root = std::env::temp_dir().join(format!("lynko-port-fixture-{}",std::process::id()));
    std::fs::create_dir_all(root.join("public")).unwrap();
    std::fs::create_dir_all(root.join("vendor")).unwrap();
    for file in ["artisan","public/index.php","vendor/autoload.php"] {
        std::fs::write(root.join(file),"<?php").unwrap();
    }
    let listener=TcpListener::bind(("127.0.0.1",0)).unwrap();
    let port=listener.local_addr().unwrap().port();
    let log=root.join("port.log");
    assert!(launch(root.to_str().unwrap(),"/bin/sh",log.to_str().unwrap(),port,0,"").is_err());
    drop(listener);
    std::fs::remove_dir_all(root).unwrap();
}

#[test]
#[ignore = "Requiere PHP CLI"]
fn real_php() {
    use std::{
        io::{Read, Write},
        net::TcpStream,
        time::Duration,
    };
    let root = std::env::temp_dir().join(format!("lynko php {}", std::process::id()));
    for sub in ["public", "vendor"] {
        std::fs::create_dir_all(root.join(sub)).unwrap();
    }
    for file in ["public/index.php", "vendor/autoload.php", "artisan"] {
        std::fs::write(root.join(file), "<?php ").unwrap();
    }
    std::fs::write(
        root.join("server.php"),
        "<?php lynko_dump('recibido'); echo 'Lynko OK';",
    )
    .unwrap();
    let port = TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let log = root.join("prueba.log");
    launch(
        root.to_str().unwrap(),
        &std::env::var("LYNKO_PHP")
            .or_else(|_| std::env::var("FARO_PHP"))
            .unwrap_or_else(|_| "php".into()),
        log.to_str().unwrap(),
        port,
        4,
        concat!(env!("CARGO_MANIFEST_DIR"), "/Resources"),
    )
    .unwrap();
    let mut answer = String::new();
    for _ in 0..60 {
        if let Ok(mut stream) = TcpStream::connect(("127.0.0.1", port)) {
            stream
                .set_read_timeout(Some(Duration::from_secs(3)))
                .unwrap();
            stream
                .write_all(b"GET /prueba HTTP/1.0\r\nHost: localhost\r\n\r\n")
                .unwrap();
            stream.read_to_string(&mut answer).unwrap();
            break;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    job_state(port, true);
    assert!(
        answer.contains("Lynko OK"),
        "{} {:?}",
        answer,
        std::fs::read_to_string(log)
    );
    assert!(std::fs::read_to_string(root.join("prueba.log.dump"))
        .unwrap()
        .contains("recibido"));
    std::fs::remove_dir_all(root).unwrap();
}
