//! 用户配置的原子磁盘存储（`$HOME/Library/Application Support/Rinse/config.json`）。
//!
//! 唯一允许的写动作是：创建 Rinse 目录、写同目录临时文件、`fsync`、`rename`。
//! 不删除任何用户文件，也不调用外部命令。

use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::path::{Path, PathBuf};

use rinse_core::{ConfigError, ConfigStore, RinseConfig};

/// 正式配置文件名。
pub const CONFIG_FILE_NAME: &str = "config.json";
/// 原子替换用的临时文件名。
pub const TEMP_FILE_NAME: &str = "config.json.tmp";

/// 原生 `ConfigStore`：JSON 落盘，读时校验并规范化。
#[derive(Debug, Default, Clone, Copy)]
pub struct FileConfigStore;

impl FileConfigStore {
    /// 配置文件的绝对路径。
    #[must_use]
    pub fn config_path(home: &Path) -> PathBuf {
        home.join("Library/Application Support/Rinse")
            .join(CONFIG_FILE_NAME)
    }

    fn temp_path(home: &Path) -> PathBuf {
        home.join("Library/Application Support/Rinse")
            .join(TEMP_FILE_NAME)
    }
}

impl ConfigStore for FileConfigStore {
    fn load(&self, home: &Path) -> Result<Option<RinseConfig>, ConfigError> {
        let path = Self::config_path(home);
        let bytes = match fs::read(&path) {
            Ok(bytes) => bytes,
            Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(err) => return Err(ConfigError::Io(err.to_string())),
        };
        let mut config: RinseConfig = serde_json::from_slice(&bytes)
            .map_err(|err| ConfigError::Corrupted(err.to_string()))?;
        config
            .normalize_and_validate(home)
            .map_err(|err| match err {
                ConfigError::InvalidPath(message) => ConfigError::Corrupted(message),
                other => other,
            })?;
        Ok(Some(config))
    }

    fn save(&self, home: &Path, config: &RinseConfig) -> Result<(), ConfigError> {
        let mut normalized = config.clone();
        normalized.normalize_and_validate(home)?;
        let path = Self::config_path(home);
        let parent = path
            .parent()
            .ok_or_else(|| ConfigError::Io("配置目录不可用".to_owned()))?;
        fs::create_dir_all(parent).map_err(|err| ConfigError::Io(err.to_string()))?;
        let json = serde_json::to_vec_pretty(&normalized)
            .map_err(|err| ConfigError::Io(err.to_string()))?;
        let temp = Self::temp_path(home);
        let mut file = OpenOptions::new()
            .create(true)
            .truncate(true)
            .write(true)
            .open(&temp)
            .map_err(|err| ConfigError::Io(err.to_string()))?;
        file.write_all(&json)
            .and_then(|()| file.sync_all())
            .map_err(|err| ConfigError::Io(err.to_string()))?;
        drop(file);
        fs::rename(&temp, &path).map_err(|err| ConfigError::Io(err.to_string()))?;
        if let Ok(dir) = File::open(parent) {
            let _ = dir.sync_all();
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use rinse_core::{CONFIG_SCHEMA_VERSION, ConfigStore, RinseConfig};
    use rinse_testkit::FixtureHome;

    use super::FileConfigStore;

    #[test]
    fn missing_file_is_none() {
        let home = FixtureHome::empty();
        assert_eq!(FileConfigStore.load(home.path()).expect("load"), None);
    }

    #[test]
    fn round_trips_and_normalizes() {
        let home = FixtureHome::empty();
        let config = RinseConfig {
            excluded_paths: vec![home.path().join("Downloads")],
            ..RinseConfig::default()
        };
        FileConfigStore.save(home.path(), &config).expect("save");
        let loaded = FileConfigStore
            .load(home.path())
            .expect("load")
            .expect("exists");
        assert_eq!(loaded, config);
        assert_eq!(loaded.schema_version, CONFIG_SCHEMA_VERSION);
    }

    #[test]
    fn corrupted_json_is_reported() {
        let home = FixtureHome::empty();
        home.write_file("Library/Application Support/Rinse/config.json", 0);
        let path = FileConfigStore::config_path(home.path());
        std::fs::write(path, b"{not json").expect("write");
        assert!(matches!(
            FileConfigStore.load(home.path()),
            Err(rinse_core::ConfigError::Corrupted(_))
        ));
    }
}
