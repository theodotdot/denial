//! Optional controller unlock pattern. Like the numeric PIN, the pattern is
//! an alternative to the account password for the lock screen; it is stored as
//! an Argon2id hash in the user's private state directory and every attempt is
//! verified inside the authentication worker with the same rate limit and PAM
//! account policy. Patterns are 4–12 pad button tokens (A B X Y U D L R S E H
//! Q N P O) and are never persisted in plain text.

use super::*;
use argon2::password_hash::{PasswordHash, PasswordHasher, PasswordVerifier, SaltString};
use argon2::{Algorithm, Argon2, Params, Version};
use serde_json::{Value, json};
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt};
use std::path::PathBuf;

pub(super) const MIN_LENGTH: usize = 4;
pub(super) const MAX_LENGTH: usize = 12;
const RECORD_VERSION: u64 = 1;
const MAX_RECORD_BYTES: u64 = 32768;
const SALT_BYTES: usize = 16;
// Keep the same OWASP Argon2id baseline as the lock PIN record.
const MEMORY_KIB: u32 = 19 * 1024;
const PASSES: u32 = 2;
const TOKENS: &[u8] = b"ABXYUDLRSEHQNPO";

pub(super) fn valid_combo(sequence: &[u8]) -> bool {
    (MIN_LENGTH..=MAX_LENGTH).contains(&sequence.len())
        && sequence.iter().all(|byte| TOKENS.contains(byte))
}

#[derive(Clone, Debug)]
pub(super) struct ComboStore {
    path: PathBuf,
}

pub(super) struct ComboRecord {
    length: u32,
    hash: String,
}

impl ComboRecord {
    pub(super) fn length(&self) -> u32 {
        self.length
    }

    pub(super) fn verify(&self, sequence: &[u8]) -> bool {
        if sequence.len() != self.length as usize || !valid_combo(sequence) {
            return false;
        }
        PasswordHash::new(&self.hash)
            .is_ok_and(|hash| Argon2::default().verify_password(sequence, &hash).is_ok())
    }
}

impl ComboStore {
    pub(super) fn for_current_user() -> Option<Self> {
        let state_home = std::env::var_os("XDG_STATE_HOME")
            .map(PathBuf::from)
            .filter(|path| path.is_absolute())
            .or_else(|| {
                std::env::var_os("HOME")
                    .map(PathBuf::from)
                    .filter(|path| path.is_absolute())
                    .map(|home| home.join(".local/state"))
            })?;
        Some(Self::at(state_home.join("denial/lock-combo")))
    }

    pub(super) fn at(path: PathBuf) -> Self {
        Self { path }
    }

    pub(super) fn load(&self) -> io::Result<Option<ComboRecord>> {
        let mut file = match OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
            .open(&self.path)
        {
            Ok(file) => file,
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(error) => return Err(error),
        };
        let metadata = file.metadata()?;
        // SAFETY: getuid has no preconditions and cannot fail.
        let uid = unsafe { libc::getuid() };
        if !metadata.is_file() || metadata.uid() != uid || metadata.len() > MAX_RECORD_BYTES {
            return Err(invalid_record());
        }
        let mut text = String::new();
        Read::by_ref(&mut file)
            .take(MAX_RECORD_BYTES)
            .read_to_string(&mut text)?;
        let record: Value = serde_json::from_str(&text).map_err(|_| invalid_record())?;
        let length = record
            .get("length")
            .and_then(Value::as_u64)
            .filter(|length| (MIN_LENGTH as u64..=MAX_LENGTH as u64).contains(length))
            .ok_or_else(invalid_record)?;
        if record.get("version").and_then(Value::as_u64) != Some(RECORD_VERSION) {
            return Err(invalid_record());
        }
        let hash = record
            .get("hash")
            .and_then(Value::as_str)
            .filter(|hash| {
                PasswordHash::new(hash)
                    .is_ok_and(|hash| hash.algorithm == Algorithm::Argon2id.ident())
            })
            .ok_or_else(invalid_record)?;
        Ok(Some(ComboRecord {
            length: length as u32,
            hash: hash.to_owned(),
        }))
    }

    pub(super) fn save(&self, sequence: &[u8]) -> io::Result<u32> {
        let _change = self.change_lock()?;
        if !valid_combo(sequence) {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        let mut salt = [0u8; SALT_BYTES];
        fill_random(&mut salt)?;
        let salt = SaltString::encode_b64(&salt).map_err(|_| invalid_record())?;
        let params = Params::new(MEMORY_KIB, PASSES, 1, None).map_err(|_| invalid_record())?;
        let hash = Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
            .hash_password(sequence, &salt)
            .map_err(|_| invalid_record())?
            .to_string();
        let length = sequence.len() as u32;
        let record = json!({"version": RECORD_VERSION, "length": length, "hash": hash});
        self.replace(record.to_string().as_bytes())?;
        Ok(length)
    }

    pub(super) fn clear(&self) -> io::Result<()> {
        let _change = self.change_lock()?;
        match fs::remove_file(&self.path) {
            Err(error) if error.kind() != io::ErrorKind::NotFound => Err(error),
            _ => Ok(()),
        }
    }

    fn change_lock(&self) -> io::Result<File> {
        use std::os::fd::AsRawFd;
        let directory = self.path.parent().ok_or(io::ErrorKind::InvalidInput)?;
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(directory)?;
        let lock = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW | libc::O_CLOEXEC)
            .open(self.path.with_extension("lock"))?;
        if unsafe { libc::flock(lock.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
            return Err(io::ErrorKind::WouldBlock.into());
        }
        Ok(lock)
    }

    fn replace(&self, contents: &[u8]) -> io::Result<()> {
        let directory = self.path.parent().ok_or(io::ErrorKind::InvalidInput)?;
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(directory)?;
        let staging = directory.join(format!(".lock-combo.{}", std::process::id()));
        let result = (|| {
            let mut file = OpenOptions::new()
                .write(true)
                .create_new(true)
                .mode(0o600)
                .open(&staging)?;
            file.write_all(contents)?;
            file.sync_all()?;
            fs::rename(&staging, &self.path)?;
            File::open(directory)?.sync_all()
        })();
        if result.is_err() {
            let _ = fs::remove_file(&staging);
        }
        result
    }
}

fn invalid_record() -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidData,
        "invalid controller unlock record",
    )
}

fn fill_random(bytes: &mut [u8]) -> io::Result<()> {
    let mut filled = 0;
    while filled < bytes.len() {
        // SAFETY: the pointer and length describe the unfilled tail of `bytes`.
        let count = unsafe {
            libc::getrandom(bytes[filled..].as_mut_ptr().cast(), bytes.len() - filled, 0)
        };
        if count < 0 {
            let error = io::Error::last_os_error();
            if error.kind() != io::ErrorKind::Interrupted {
                return Err(error);
            }
            continue;
        }
        filled += count as usize;
    }
    Ok(())
}

/// `deniald --lock-combo`: the optional controller-unlock recorder runs this
/// as the session user. Commands come one per stdin line: `status`; `set` +
/// pattern tokens; `clear`. The pattern travels over stdin, never argv.
pub fn run_settings() -> Result<(), Box<dyn Error>> {
    let store = ComboStore::for_current_user().ok_or("no state directory for controller unlock")?;
    let mut input = io::BufReader::new(io::stdin());
    let command = read_bounded_line(&mut input)?.ok_or("controller unlock command closed")?;
    let reply = match command.as_slice() {
        b"status" => status_event(&store),
        b"set" => {
            let sequence = read_bounded_line(&mut input)?.ok_or("controller pattern closed")?;
            if valid_combo(&sequence) {
                json!({"event": "saved", "length": store.save(&sequence)?})
            } else {
                json!({"event": "invalid-combo"})
            }
        }
        b"clear" => {
            store.clear()?;
            json!({"event": "cleared"})
        }
        _ => return Err("unknown controller unlock command".into()),
    };
    println!("{reply}");
    Ok(())
}

fn status_event(store: &ComboStore) -> Value {
    match store.load() {
        Ok(record) => json!({
            "event": "status",
            "length": record.as_ref().map_or(0, ComboRecord::length),
        }),
        Err(error) => {
            eprintln!("controller unlock record: {error}");
            json!({"event": "status", "length": 0, "invalid": true})
        }
    }
}
