use std::{
    env, fs,
    path::PathBuf,
    process::{Command, ExitCode},
};

const VERSION: &str = env!("LYNKO_APP_VERSION");

fn usage() {
    println!(
        "Lynko {VERSION}\n\nUso: lynko <comando> [opciones]\n\nConsultas disponibles:\n  --version              Muestra la versión\n  help                   Muestra esta ayuda\n  doctor [--json]        Comprueba herramientas locales\n  status [--json]        Estado básico del entorno\n  sites list [--json]    Lista proyectos registrados\n  services list [--json] Lista servicios registrados\n  php list               Detecta ejecutables PHP conocidos\n\nLas acciones start/stop y logs por proyecto se mantienen en la interfaz\nhasta compartir de forma segura el supervisor y el índice de registros."
    );
}

fn json_escape(value: &str) -> String {
    value
        .replace('\\', "\\\\")
        .replace('"', "\\\"")
        .replace('\n', "\\n")
        .replace('\r', "\\r")
        .replace('\t', "\\t")
}

fn db_path() -> PathBuf {
    let home = env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    home.join("Library/Application Support/Lynko/lynko.sqlite")
}

fn query(sql: &str) -> Result<Vec<String>, String> {
    let db = db_path();
    if !db.is_file() {
        return Ok(Vec::new());
    }

    let output = Command::new("/usr/bin/sqlite3")
        .args(["-readonly", "-noheader", "-separator", "\t"])
        .arg(db)
        .arg(sql)
        .output()
        .map_err(|error| format!("No se pudo ejecutar sqlite3: {error}"))?;

    if !output.status.success() {
        return Err(format!(
            "No se pudo consultar la base local: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        ));
    }

    Ok(String::from_utf8_lossy(&output.stdout)
        .lines()
        .map(str::to_owned)
        .collect())
}

fn list(kind: &str, json: bool) -> Result<(), String> {
    let sql = match kind {
        "sites" => "SELECT name || char(9) || root || char(9) || port FROM projects ORDER BY name;",
        "services" => "SELECT kind || char(9) || id FROM services ORDER BY kind;",
        _ => return Err("Subcomando desconocido.".into()),
    };
    let rows = query(sql)?;

    if json {
        let values: Vec<String> = rows
            .iter()
            .map(|row| format!("\"{}\"", json_escape(row)))
            .collect();
        println!("{{\"{}\":[{}]}}", kind, values.join(","));
    } else if rows.is_empty() {
        println!(
            "No hay {} registrados.",
            if kind == "sites" {
                "proyectos"
            } else {
                "servicios"
            }
        );
    } else {
        for row in rows {
            println!("{row}");
        }
    }

    Ok(())
}

fn doctor(json: bool) {
    let checks = [
        "swiftc", "cargo", "rustc", "perl", "php", "node", "composer",
    ];
    let path = env::var_os("PATH").unwrap_or_default();
    let found: Vec<(&str, bool)> = checks
        .iter()
        .map(|name| {
            let present = env::split_paths(&path).any(|dir| dir.join(name).is_file());
            (*name, present)
        })
        .collect();

    if json {
        let fields = found
            .iter()
            .map(|(name, ok)| format!("\"{}\":{}", name, ok))
            .collect::<Vec<_>>();
        println!(
            "{{\"version\":\"{VERSION}\",\"architecture\":\"{}\",\"checks\":{{{}}}}}",
            env::consts::ARCH,
            fields.join(",")
        );
    } else {
        println!("Lynko Doctor CLI · {VERSION} · {}", env::consts::ARCH);
        for (name, ok) in found {
            println!(
                "{:10} {}",
                name,
                if ok { "disponible" } else { "no detectado" }
            );
        }
    }
}

fn run() -> Result<(), String> {
    let args: Vec<String> = env::args().skip(1).collect();
    let json = args.iter().any(|arg| arg == "--json");

    match args.first().map(String::as_str) {
        None | Some("help") | Some("--help") | Some("-h") => usage(),
        Some("--version") | Some("-V") => println!("lynko {VERSION}"),
        Some("doctor") => doctor(json),
        Some("status") => {
            if json {
                println!(
                    "{{\"application\":\"Lynko\",\"version\":\"{VERSION}\",\"architecture\":\"{}\",\"database_exists\":{}}}",
                    env::consts::ARCH,
                    db_path().is_file()
                );
            } else {
                println!(
                    "Lynko {VERSION} · {} · base local {}",
                    env::consts::ARCH,
                    if db_path().is_file() {
                        "detectada"
                    } else {
                        "aún no creada"
                    }
                );
            }
        }
        Some("sites") | Some("services") if args.get(1).map(String::as_str) == Some("list") => {
            list(&args[0], json)?;
        }
        Some("php") if args.get(1).map(String::as_str) == Some("list") => {
            let mut paths = vec![
                PathBuf::from("/opt/local/bin/php"),
                PathBuf::from("/usr/bin/php"),
                PathBuf::from("/usr/local/bin/php"),
            ];

            if let Some(home) = env::var_os("HOME") {
                let root =
                    PathBuf::from(home).join("Library/Application Support/Lynko/Runtimes/php");
                if let Ok(entries) = fs::read_dir(root) {
                    for entry in entries.flatten() {
                        paths.push(entry.path().join("bin/php"));
                    }
                }
            }

            paths.sort();
            paths.dedup();
            for path in paths {
                if path.is_file() {
                    println!("{}", path.display());
                }
            }
        }
        Some("logs") => {
            return Err(
                "La consulta de registros por proyecto requiere el índice de registros de la interfaz; no se simulan ni se leen rutas arbitrarias."
                    .into(),
            );
        }
        Some("sites") | Some("services") | Some("php") => {
            return Err("Uso: lynko sites list | services list | php list".into());
        }
        Some("start") | Some("stop") => {
            return Err(
                "start/stop no están habilitados en la CLI inicial; usa la interfaz para conservar el supervisor de procesos."
                    .into(),
            );
        }
        Some(other) => return Err(format!("Comando desconocido: {other}. Ejecuta lynko help.")),
    }

    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("lynko: {error}");
            ExitCode::from(2)
        }
    }
}
