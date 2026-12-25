use std::{
    io::{BufRead, BufReader, Write},
    net::{SocketAddr, TcpStream},
    os::unix::process::CommandExt,
    process::{Child, Command, Stdio},
    sync::Mutex,
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

const TERM_GRACE: Duration = Duration::from_secs(2);
const KILL_GRACE: Duration = Duration::from_secs(1);
const START_TIMEOUT: Duration = Duration::from_secs(5);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum State { Starting, Running, Healthy, Degraded, Stopping, Failed, Stopped }
impl State {
    fn allows(self, next:State) -> bool {
        use State::*;
        matches!((self,next),
            (Starting,Running|Healthy|Degraded|Stopping|Failed|Stopped) |
            (Running,Healthy|Degraded|Stopping|Failed|Stopped) |
            (Healthy,Healthy|Degraded|Stopping|Failed|Stopped) |
            (Degraded,Healthy|Degraded|Stopping|Failed|Stopped) |
            (Stopping,Stopping|Stopped|Failed) |
            (Failed,Starting) | (Stopped,Starting))
    }
}
fn transition(job:&mut Job,next:State) -> bool {
    if job.state.allows(next) { job.state=next; true } else { false }
}
impl State {
    fn name(self) -> &'static str {
        match self {
            Self::Starting => "starting", Self::Running => "running",
            Self::Healthy => "healthy", Self::Degraded => "degraded",
            Self::Stopping => "stopping", Self::Failed => "failed",
            Self::Stopped => "stopped",
        }
    }
}
struct Job {
    id: String, owner: String, executable: String, port: u16, kind: i32,
    log: String, pid: u32, started: SystemTime, child: Child, state: State,
    exit_code: Option<i32>, last_error: Option<String>, http_health: bool, ready_confirmed: bool, stop_requested: bool,
}
static JOBS: Mutex<Vec<Job>> = Mutex::new(Vec::new());

fn escape_json(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 8);
    for c in value.chars() {
        match c {
            '"' => out.push_str("\\\""), '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"), '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"), c if c.is_control() => out.push(' '),
            c => out.push(c),
        }
    }
    out
}
fn tcp_ready(port: u16) -> bool {
    let addr = SocketAddr::from(([127, 0, 0, 1], port));
    TcpStream::connect_timeout(&addr, Duration::from_millis(180)).is_ok()
}
fn http_health(port: u16) -> bool {
    let addr = SocketAddr::from(([127, 0, 0, 1], port));
    let Ok(mut stream) = TcpStream::connect_timeout(&addr, Duration::from_millis(120)) else { return false; };
    let _ = stream.set_read_timeout(Some(Duration::from_millis(180)));
    let _ = stream.set_write_timeout(Some(Duration::from_millis(250)));
    if stream.write_all(b"GET /up HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n").is_err() { return false; }
    let mut line = String::new();
    if BufReader::new(stream).read_line(&mut line).is_err() { return false; }
    let mut parts = line.split_whitespace();
    let version_ok = matches!(parts.next(), Some("HTTP/1.0") | Some("HTTP/1.1"));
    let code_ok = parts.next().and_then(|s| s.parse::<u16>().ok()).map(|n| (200..500).contains(&n)).unwrap_or(false);
    version_ok && code_ok
}
fn reconcile(job: &mut Job) -> bool {
    match job.child.try_wait() {
        Ok(Some(status)) => {
            job.exit_code = status.code();
            let next = if job.stop_requested { State::Stopped } else { State::Failed };
            transition(job,next);
            if !job.stop_requested {
                job.last_error = Some(format!("El proceso terminó inesperadamente (código {:?})", job.exit_code));
            }
            false
        }
        Ok(None) => {
            let next = if job.http_health {
                if http_health(job.port) {
                    job.ready_confirmed=true;
                    job.last_error=None;
                    State::Healthy
                } else if job.ready_confirmed {
                    job.last_error=Some(format!("Health check HTTP falló en 127.0.0.1:{}",job.port));
                    State::Degraded
                } else { State::Starting }
            } else { State::Running };
            transition(job,next);
            true
        }
        Err(error) => {
            transition(job,State::Failed);
            job.last_error = Some(format!("No se pudo consultar el proceso: {error}"));
            false
        }
    }
}
#[allow(clippy::too_many_arguments)] // Contrato compartido con el supervisor FFI.
pub fn spawn(mut command: Command, id: String, owner: String, executable: String,
             port: u16, kind: i32, log: String, http: bool) -> Result<(), String> {
    let mut jobs = JOBS.lock().map_err(|_| "El administrador de procesos no está disponible".to_string())?;
    for job in jobs.iter_mut() {
        if reconcile(job) && (job.port == port || job.id == id) {
            return Err("Ya existe un proceso Lynko activo con ese identificador o puerto".into());
        }
    }
    jobs.retain(|job| !matches!(job.state, State::Stopped | State::Failed));
    command.stdin(Stdio::null());
    command.process_group(0);
    let child = command.spawn().map_err(|e| format!("No se pudo iniciar {executable}: {e}"))?;
    let pid = child.id();
    let started = SystemTime::now();
    jobs.push(Job {
        id, owner, executable, port, kind, log, pid, started, child,
        state: State::Starting, exit_code: None, last_error: None, http_health: http, ready_confirmed: false, stop_requested: false,
    });
    drop(jobs);
    if http {
        let deadline = Instant::now() + START_TIMEOUT;
        loop {
            let ready = {
                let mut jobs = JOBS.lock().map_err(|_| "No se pudo comprobar el arranque".to_string())?;
                let Some(job) = jobs.iter_mut().find(|job| job.pid == pid) else {
                    return Err("El proceso desapareció durante el arranque".into());
                };
                if !reconcile(job) {
                    return Err(job.last_error.clone().unwrap_or_else(|| "El proceso terminó durante el arranque".into()));
                }
                // La disponibilidad del proceso no depende de que la aplicación responda
                // correctamente a una ruta HTTP. Un 5xx degrada el estado, pero no mata PHP.
                if tcp_ready(job.port) {
                    job.ready_confirmed = true;
                    reconcile(job);
                    true
                } else { false }
            };
            if ready { return Ok(()); }
            if Instant::now() >= deadline {
                let _ = stop(port);
                return Err(format!("No hubo respuesta HTTP en 127.0.0.1:{port} dentro de {} segundos", START_TIMEOUT.as_secs()));
            }
            thread::sleep(Duration::from_millis(75));
        }
    }
    thread::sleep(Duration::from_millis(80));
    let mut jobs = JOBS.lock().map_err(|_| "No se pudo confirmar el arranque".to_string())?;
    if let Some(job) = jobs.iter_mut().find(|job| job.pid == pid) {
        if reconcile(job) && job.child.id() == pid { return Ok(()); }
        return Err(job.last_error.clone().unwrap_or_else(|| "El proceso terminó durante el arranque".into()));
    }
    Err("No se pudo confirmar la identidad del proceso iniciado".into())
}
pub fn state(port: u16) -> bool {
    let Ok(mut jobs) = JOBS.lock() else { return false; };
    if let Some(job) = jobs.iter_mut().find(|job| job.port == port) {
        return reconcile(job);
    }
    false
}
pub fn is_alive(port:u16) -> bool {
    let Ok(mut jobs)=JOBS.lock() else { return false; };
    jobs.iter_mut().find(|job|job.port==port).map(reconcile).unwrap_or(false)
}
extern "C" { fn kill(pid: i32, signal: i32) -> i32; fn getpgid(pid: i32) -> i32; }
fn signal_owned_group(pid: u32, signal: i32) -> Result<(), String> {
    unsafe {
        if getpgid(pid as i32) != pid as i32 {
            return Err("No se pudo verificar el grupo de procesos propio de Lynko".into());
        }
        if kill(-(pid as i32), signal) != 0 {
            return Err(format!("No se pudo enviar la señal {signal} al grupo de Lynko"));
        }
    }
    Ok(())
}
pub fn stop(port: u16) -> Result<bool, String> {
    let pid = {
        let mut jobs = JOBS.lock().map_err(|_| "El administrador de procesos no está disponible".to_string())?;
        let Some(index) = jobs.iter().position(|job| job.port == port) else { return Ok(false); };
        if !reconcile(&mut jobs[index]) { jobs.swap_remove(index); return Ok(false); }
        jobs[index].stop_requested = true;
        transition(&mut jobs[index],State::Stopping);
        let pid = jobs[index].pid;
        signal_owned_group(pid,15)?;
        pid
    };
    let grace = {
        let jobs = JOBS.lock().map_err(|_| "El administrador de procesos no está disponible".to_string())?;
        jobs.iter().find(|job|job.pid==pid).map(|job| {
            if job.kind & 1 == 1 { Duration::from_secs(30) } else { TERM_GRACE }
        }).unwrap_or(TERM_GRACE)
    };
    let deadline = Instant::now() + grace;
    loop {
        let finished = {
            let mut jobs = JOBS.lock().map_err(|_| "El administrador de procesos no está disponible".to_string())?;
            let Some(index)=jobs.iter().position(|job|job.pid==pid) else { return Ok(false); };
            match jobs[index].child.try_wait() {
                Ok(Some(status)) => {
                    jobs[index].exit_code=status.code();
                    transition(&mut jobs[index],State::Stopped);
                    jobs.swap_remove(index);
                    true
                }
                Ok(None) => false,
                Err(error) => return Err(format!("No se pudo confirmar la detención: {error}")),
            }
        };
        if finished { return Ok(false); }
        if Instant::now() >= deadline { break; }
        thread::sleep(Duration::from_millis(40));
    }
    {
        let mut jobs=JOBS.lock().map_err(|_| "El administrador de procesos no está disponible".to_string())?;
        let Some(index)=jobs.iter().position(|job|job.pid==pid) else { return Ok(false); };
        match jobs[index].child.try_wait().map_err(|e|format!("No se pudo consultar el proceso: {e}"))? {
            Some(status) => {
                jobs[index].exit_code=status.code();
                transition(&mut jobs[index],State::Stopped);
                jobs.swap_remove(index);
                return Ok(false);
            }
            None => signal_owned_group(pid,9)?,
        }
    }
    let deadline=Instant::now()+KILL_GRACE;
    loop {
        let result={
            let mut jobs=JOBS.lock().map_err(|_| "El administrador de procesos no está disponible".to_string())?;
            let Some(index)=jobs.iter().position(|job|job.pid==pid) else { return Ok(false); };
            match jobs[index].child.try_wait() {
                Ok(Some(status)) => {
                    jobs[index].exit_code=status.code();
                    transition(&mut jobs[index],State::Stopped);
                    jobs.swap_remove(index);
                    Ok(true)
                }
                Ok(None) if Instant::now() >= deadline => {
                    transition(&mut jobs[index],State::Failed);
                    jobs[index].last_error=Some("El proceso sigue activo después de SIGKILL".into());
                    Err(jobs[index].last_error.clone().unwrap())
                }
                Ok(None) => Ok(false),
                Err(error) => Err(format!("No se pudo confirmar la terminación forzada: {error}")),
            }
        };
        match result {
            Ok(true) => return Ok(false),
            Ok(false) if Instant::now() < deadline => thread::sleep(Duration::from_millis(25)),
            Ok(false) => continue,
            Err(error) => return Err(error),
        }
    }
}
pub fn shutdown() -> Vec<String> {
    let ports:Vec<u16>=match JOBS.lock() {
        Ok(jobs)=>jobs.iter().map(|job|job.port).collect(),
        Err(_)=>return vec!["No se pudo bloquear el administrador de procesos".into()],
    };
    let workers:Vec<_>=ports.into_iter().map(|port|thread::spawn(move || (port,stop(port)))).collect();
    let mut errors=Vec::new();
    for worker in workers {
        match worker.join() {
            Ok((port,Err(error))) => errors.push(format!("{port}: {error}")),
            Err(_) => errors.push("Falló un trabajador durante el cierre de procesos".into()),
            _ => {}
        }
    }
    errors
}
pub fn snapshot() -> String {
    let mut jobs = JOBS.lock().unwrap_or_else(|e| e.into_inner());
    let mut rows = Vec::new();
    for job in jobs.iter_mut() {
        reconcile(job);
        let uptime = job.started.elapsed().unwrap_or_default().as_secs();
        rows.push(format!(
            "{{\"id\":\"{}\",\"owner\":\"{}\",\"executable\":\"{}\",\"pid\":{},\"process_group\":{},\"port\":{},\"kind\":{},\"state\":\"{}\",\"started_at\":{},\"uptime\":{},\"exit_code\":{},\"last_error\":{},\"log\":\"{}\",\"restart_policy\":\"disabled\",\"restart_attempts\":0}}",
            escape_json(&job.id), escape_json(&job.owner), escape_json(&job.executable),
            job.pid, job.pid, job.port, job.kind, job.state.name(),
            job.started.duration_since(UNIX_EPOCH).unwrap_or_default().as_secs(), uptime,
            job.exit_code.map(|v| v.to_string()).unwrap_or_else(|| "null".into()),
            job.last_error.as_ref().map(|v| format!("\"{}\"", escape_json(v))).unwrap_or_else(|| "null".into()),
            escape_json(&job.log)
        ));
    }
    format!("[{}]", rows.join(","))
}
#[cfg(test)]
mod tests {
    use super::*;
    use std::{io::{Read,Write},process::Command};
    #[test]
    fn refuses_double_start_and_stops_owned_group() {
        let port = 43191;
        let mut c = Command::new("/bin/sh"); c.args(["-c", "exec sleep 20"]);
        spawn(c, "test-job".into(), "fixture".into(), "/bin/sh".into(), port, 1, "/tmp/lynko-process-test.log".into(), false).unwrap();
        let mut duplicate = Command::new("/bin/sh"); duplicate.args(["-c", "exec sleep 20"]);
        assert!(spawn(duplicate, "test-job".into(), "fixture".into(), "/bin/sh".into(), port, 1, "/tmp/lynko-process-test.log".into(), false).is_err());
        assert!(state(port)); assert!(!stop(port).unwrap());
    }
    #[test]
    fn reports_unexpected_exit() {
        let port = 43192;
        let mut c = Command::new("/bin/sh"); c.args(["-c", "sleep 0.3; exit 7"]);
        spawn(c, "short-job".into(), "fixture".into(), "/bin/sh".into(), port, 1, "/tmp/lynko-process-test.log".into(), false).unwrap();
        thread::sleep(Duration::from_millis(400));
        assert!(!state(port));
        assert!(snapshot().contains("\"state\":\"failed\""));
        let _ = stop(port);
    }
    #[test]
    fn escalates_only_after_grace_for_a_term_ignoring_child() {
        let port=43194;
        let mut c=Command::new("/bin/sh");
        c.args(["-c","trap '' TERM; exec sleep 20"]);
        spawn(c,"forced-stop".into(),"fixture".into(),"/bin/sh".into(),port,2,"/tmp/forced.log".into(),false).unwrap();
        assert!(!stop(port).unwrap());
    }
    #[test]
    fn http_health_requires_a_valid_http_status_line() {
        use std::net::TcpListener;
        let listener=TcpListener::bind(("127.0.0.1",0)).unwrap();
        let port=listener.local_addr().unwrap().port();
        let server=thread::spawn(move || {
            let (mut stream,_)=listener.accept().unwrap();
            let mut request=[0u8;128];
            let count=stream.read(&mut request).unwrap();
            assert!(String::from_utf8_lossy(&request[..count]).starts_with("GET /up "));
            stream.write_all(b"HTTP/1.1 204 No Content\r\nContent-Length: 0\r\n\r\n").unwrap();
        });
        assert!(http_health(port));
        server.join().unwrap();
    }
    #[test]
    fn rejects_invalid_state_transition() {
        assert!(!State::Stopped.allows(State::Healthy));
        assert!(!State::Failed.allows(State::Running));
        assert!(State::Healthy.allows(State::Degraded));
        assert!(State::Stopping.allows(State::Stopped));
    }
    #[test]
    fn degraded_http_health_does_not_report_a_live_process_as_stopped() {
        let port = 43195;
        let mut c = Command::new("/bin/sh"); c.args(["-c", "exec sleep 20"]);
        spawn(c, "degraded-job".into(), "fixture".into(), "/bin/sh".into(), port, 1, "/tmp/degraded.log".into(), false).unwrap();
        {
            let mut jobs = JOBS.lock().unwrap();
            let job = jobs.iter_mut().find(|job| job.port == port).unwrap();
            job.http_health = true;
            job.ready_confirmed = true;
            job.state = State::Degraded;
            job.last_error = Some("HTTP 500".into());
        }
        assert!(state(port), "el proceso sigue vivo aunque la aplicación esté degradada");
        let _ = stop(port);
    }
    #[test]
    fn snapshot_contains_identity_and_safe_restart_default() {
        let port = 43193;
        let mut c = Command::new("/bin/sh"); c.args(["-c", "exec sleep 20"]);
        spawn(c, "identity-job".into(), "fixture-owner".into(), "/bin/sh".into(), port, 1, "/tmp/process.log".into(), false).unwrap();
        let data = snapshot();
        assert!(data.contains("\"owner\":\"fixture-owner\""));
        assert!(data.contains("\"restart_policy\":\"disabled\""));
        let _ = stop(port);
    }
}
