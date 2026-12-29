use std::env;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DiskhoundPaths {
    pub config_dir: PathBuf,
    pub data_dir: PathBuf,
    pub runtime_dir: PathBuf,
}

impl DiskhoundPaths {
    pub fn new(config_dir: PathBuf, data_dir: PathBuf, runtime_dir: PathBuf) -> Self {
        Self {
            config_dir,
            data_dir,
            runtime_dir,
        }
    }

    pub fn resolve() -> Self {
        let home = real_home_dir();
        let is_dev = env::var("DISKHOUND_DEV").ok().as_deref() == Some("1");

        let config_dir = env_path("DISKHOUND_CONFIG_DIR")
            .unwrap_or_else(|| home.join(".config").join("diskhound"));

        let data_dir = env_path("DISKHOUND_DATA_DIR").unwrap_or_else(|| {
            let folder = if is_dev { "diskhound-dev" } else { "diskhound" };
            default_data_dir(&home, folder)
        });

        let runtime_dir =
            env_path("DISKHOUND_RUNTIME_DIR").unwrap_or_else(|| default_runtime_dir(&data_dir));

        Self {
            config_dir,
            data_dir,
            runtime_dir,
        }
    }

    pub fn config_file(&self) -> PathBuf {
        self.config_dir.join("config.toml")
    }

    pub fn cleanup_file(&self) -> PathBuf {
        self.config_dir.join("cleanup.toml")
    }

    pub fn legacy_recipes_file(&self) -> PathBuf {
        self.config_dir.join("recipes.toml")
    }

    pub fn directory_access_file(&self) -> PathBuf {
        self.config_dir.join("directory-access.json")
    }

    pub fn history_db(&self) -> PathBuf {
        self.data_dir.join("history.db")
    }

    pub fn daemon_lock(&self) -> PathBuf {
        self.runtime_dir.join("daemon.lock")
    }

    pub fn daemon_sock(&self) -> PathBuf {
        self.runtime_dir.join("daemon.sock")
    }

    pub fn credentials_file(&self) -> PathBuf {
        if let Some(custom) = env_path("DISKHOUND_CREDENTIALS_FILE") {
            return custom;
        }
        self.config_dir.join("remote.credentials.json")
    }

    pub fn ensure_directories_exist(&self) -> io::Result<()> {
        fs::create_dir_all(&self.config_dir)?;
        fs::create_dir_all(&self.data_dir)?;
        Ok(())
    }

    pub fn ensure_runtime_dir_exists(&self) -> io::Result<()> {
        fs::create_dir_all(&self.runtime_dir)
    }
}

fn env_path(key: &str) -> Option<PathBuf> {
    env::var(key)
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .map(|s| PathBuf::from(expand_tilde(&s)))
}

#[cfg(target_os = "macos")]
fn default_data_dir(home: &Path, folder: &str) -> PathBuf {
    home.join("Library")
        .join("Application Support")
        .join(folder)
}

#[cfg(not(target_os = "macos"))]
fn default_data_dir(home: &Path, folder: &str) -> PathBuf {
    if let Some(xdg) = env_path("XDG_DATA_HOME") {
        xdg.join(folder)
    } else {
        home.join(".local").join("share").join(folder)
    }
}

#[cfg(target_os = "macos")]
fn default_runtime_dir(data_dir: &Path) -> PathBuf {
    data_dir.to_path_buf()
}

#[cfg(not(target_os = "macos"))]
fn default_runtime_dir(_data_dir: &Path) -> PathBuf {
    if let Some(xdg) = env_path("XDG_RUNTIME_DIR") {
        xdg.join("diskhound")
    } else {
        let uid = unsafe { libc::geteuid() };
        PathBuf::from(format!("/tmp/diskhound-{uid}"))
    }
}

pub fn real_home_dir() -> PathBuf {
    if let Ok(custom) = env::var("DISKHOUND_HOME") {
        if !custom.trim().is_empty() {
            return PathBuf::from(custom);
        }
    }
    if let Ok(home) = env::var("HOME") {
        if !home.trim().is_empty() {
            return PathBuf::from(home);
        }
    }
    PathBuf::from("/")
}

pub fn expand_tilde(path: &str) -> String {
    expand_tilde_with_home(path, &real_home_dir())
}

pub fn expand_tilde_with_home(path: &str, home: &Path) -> String {
    if path == "~" {
        return home.to_string_lossy().into_owned();
    }
    if let Some(suffix) = path.strip_prefix("~/") {
        return home.join(suffix).to_string_lossy().into_owned();
    }
    path.to_string()
}

pub fn normalize_path(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for comp in path.components() {
        match comp {
            std::path::Component::CurDir => {}
            std::path::Component::ParentDir => {
                out.pop();
            }
            other => out.push(other.as_os_str()),
        }
    }
    if out.as_os_str().is_empty() {
        PathBuf::from("/")
    } else {
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn expands_tilde() {
        let home = Path::new("/home/tester");
        assert_eq!(expand_tilde_with_home("~", home), "/home/tester");
        assert_eq!(
            expand_tilde_with_home("~/Downloads", home),
            "/home/tester/Downloads"
        );
        assert_eq!(expand_tilde_with_home("/var/log", home), "/var/log");
    }

    #[test]
    fn normalizes_paths() {
        assert_eq!(
            normalize_path(Path::new("/a/b/../c/./d")),
            PathBuf::from("/a/c/d")
        );
    }
}
