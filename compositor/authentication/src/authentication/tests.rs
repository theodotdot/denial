use super::*;
use std::sync::atomic::{AtomicUsize, Ordering};

struct FakeBackend {
    result: BackendResult,
    calls: Arc<AtomicUsize>,
}

impl AuthenticationBackend for FakeBackend {
    fn available(&self) -> bool {
        true
    }

    fn unavailable_reason(&self) -> String {
        String::new()
    }

    fn validate_account(&self) -> Result<(), String> {
        Ok(())
    }

    fn authenticate(
        &mut self,
        _username: &str,
        conversation: &mut dyn FnMut(PromptStyle, &str) -> Option<SecureString>,
        cancelled: &dyn Fn() -> bool,
    ) -> BackendResult {
        self.calls.fetch_add(1, Ordering::Relaxed);
        let Some(mut response) = conversation(PromptStyle::EchoOff, "Password:") else {
            return BackendResult::Cancelled;
        };
        let matches = response.as_bytes() == b"correct horse";
        response.clear();
        if cancelled() {
            BackendResult::Cancelled
        } else if self.result == BackendResult::Success && matches {
            BackendResult::Success
        } else {
            self.result
        }
    }
}

struct BlockingAccountBackend {
    entered: Arc<(std::sync::Mutex<bool>, std::sync::Condvar)>,
    release: Arc<(std::sync::Mutex<bool>, std::sync::Condvar)>,
}

impl AuthenticationBackend for BlockingAccountBackend {
    fn available(&self) -> bool {
        true
    }

    fn unavailable_reason(&self) -> String {
        String::new()
    }

    fn validate_account(&self) -> Result<(), String> {
        let (lock, condition) = &*self.entered;
        *lock.lock().unwrap() = true;
        condition.notify_all();
        let (lock, condition) = &*self.release;
        let mut released = lock.lock().unwrap();
        while !*released {
            released = condition.wait(released).unwrap();
        }
        Ok(())
    }

    fn authenticate(
        &mut self,
        _username: &str,
        _conversation: &mut dyn FnMut(PromptStyle, &str) -> Option<SecureString>,
        _cancelled: &dyn Fn() -> bool,
    ) -> BackendResult {
        BackendResult::Failure
    }
}

fn wait_for_flag(flag: &Arc<(std::sync::Mutex<bool>, std::sync::Condvar)>) {
    let deadline = Instant::now() + Duration::from_secs(2);
    let (lock, condition) = &**flag;
    let mut ready = lock.lock().unwrap();
    while !*ready {
        let remaining = deadline.saturating_duration_since(Instant::now());
        assert!(!remaining.is_zero(), "timed out waiting for backend");
        let (guard, _) = condition.wait_timeout(ready, remaining).unwrap();
        ready = guard;
    }
}

fn packet(kind: u8, attempt_id: u64, argument: u32, payload: &[u8]) -> Vec<u8> {
    let mut packet = vec![0u8; HEADER_SIZE + payload.len()];
    packet[..4].copy_from_slice(MAGIC);
    packet[4..6].copy_from_slice(&VERSION.to_le_bytes());
    packet[6] = kind;
    packet[8..16].copy_from_slice(&attempt_id.to_le_bytes());
    packet[16..20].copy_from_slice(&argument.to_le_bytes());
    packet[20..24].copy_from_slice(&(payload.len() as u32).to_le_bytes());
    packet[HEADER_SIZE..].copy_from_slice(payload);
    packet
}

fn wait_for_event(
    controller: &AuthenticationController,
    predicate: impl Fn(&AuthenticationEvent) -> bool,
) -> AuthenticationEvent {
    let deadline = Instant::now() + Duration::from_secs(2);
    loop {
        if let Some(event) = controller.try_event()
            && predicate(&event)
        {
            return event;
        }
        assert!(Instant::now() < deadline, "authentication event timed out");
        thread::yield_now();
    }
}

#[test]
fn protocol_rejects_malformed_metadata_and_moves_credentials() {
    let response_packet = packet(KIND_RESPOND, 7, 3, b"secret");
    let AuthenticationCommand::Respond {
        attempt_id,
        prompt_sequence,
        response,
    } = decode(&response_packet).unwrap()
    else {
        panic!("expected response command");
    };
    assert_eq!(attempt_id, 7);
    assert_eq!(prompt_sequence, 3);
    assert_eq!(response.as_bytes(), b"secret");
    assert_eq!(
        decode(&response_packet[..response_packet.len() - 1])
            .err()
            .unwrap(),
        AuthenticationDecodeError::InvalidPayloadLength(6)
    );
    assert_eq!(
        decode(&packet(KIND_LOCK, 1, 0, b"")).err().unwrap(),
        AuthenticationDecodeError::UnexpectedMetadata
    );
    assert_eq!(
        decode(&packet(KIND_RESPOND, 1, 1, b"a\0b")).err().unwrap(),
        AuthenticationDecodeError::EmbeddedNul
    );
}

#[test]
fn initial_lock_closes_the_security_gate_before_flutter_synchronizes() {
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::new(AtomicUsize::new(0)),
        }),
        None,
        true,
    )
    .unwrap();

    assert!(controller.locked());
    assert!(controller.security_gate_locked());

    controller.synchronize();
    let state = controller
        .try_event()
        .expect("initial authentication state");
    assert!(matches!(state.kind, AuthenticationEventKind::State));
    assert!(state.state.locked);
}

#[test]
fn successful_current_conversation_unlocks_exactly_once() {
    let calls = Arc::new(AtomicUsize::new(0));
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::clone(&calls),
        }),
        None,
        false,
    )
    .unwrap();
    controller.lock();
    controller.begin(false);
    let prompt = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Prompt { .. })
    });
    let AuthenticationEventKind::Prompt { sequence, .. } = prompt.kind else {
        unreachable!();
    };
    assert!(controller.respond(
        prompt.state.attempt_id,
        sequence,
        SecureString::new(b"correct horse")
    ));
    let result = wait_for_event(&controller, |event| {
        matches!(
            event.kind,
            AuthenticationEventKind::Result { success: true, .. }
        )
    });
    assert!(!result.state.locked);
    assert!(!controller.locked());
    assert!(controller.security_gate_locked());
    controller.acknowledge_unlocked_boundary();
    assert!(!controller.security_gate_locked());
    assert_eq!(calls.load(Ordering::Relaxed), 1);
    assert!(!controller.respond(
        prompt.state.attempt_id,
        sequence,
        SecureString::new(b"duplicate")
    ));
}

#[test]
fn failure_stays_locked_and_immediate_retry_is_rate_limited() {
    let calls = Arc::new(AtomicUsize::new(0));
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Failure,
            calls: Arc::clone(&calls),
        }),
        None,
        false,
    )
    .unwrap();
    controller.lock();
    controller.begin(false);
    let prompt = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Prompt { .. })
    });
    let AuthenticationEventKind::Prompt { sequence, .. } = prompt.kind else {
        unreachable!();
    };
    assert!(controller.respond(
        prompt.state.attempt_id,
        sequence,
        SecureString::new(b"wrong")
    ));
    let result = wait_for_event(&controller, |event| {
        matches!(
            event.kind,
            AuthenticationEventKind::Result {
                success: false,
                cancelled: false
            }
        )
    });
    assert!(result.state.locked);
    assert!(result.state.cooldown_ms > 0);
    controller.begin(false);
    assert_eq!(calls.load(Ordering::Relaxed), 1);
}

#[test]
fn cancellation_invalidates_late_success() {
    let calls = Arc::new(AtomicUsize::new(0));
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls,
        }),
        None,
        false,
    )
    .unwrap();
    controller.lock();
    controller.begin(false);
    let prompt = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Prompt { .. })
    });
    controller.cancel(prompt.state.attempt_id);
    let result = wait_for_event(&controller, |event| {
        matches!(
            event.kind,
            AuthenticationEventKind::Result {
                cancelled: true,
                ..
            }
        )
    });
    assert!(result.state.locked);
    assert!(controller.locked());
    assert!(controller.security_gate_locked());
}

#[test]
fn account_without_credentials_locks_and_unlocks_with_a_swipe() {
    let calls = Arc::new(AtomicUsize::new(0));
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::clone(&calls),
        }),
        None,
        false,
    )
    .unwrap();
    lock_unpoisoned(&controller.shared.state).account_credential =
        lock_capability::Capability::Unavailable;
    assert!(controller.lock_automatically());
    assert!(controller.security_gate_locked());
    controller.begin(false);
    let result = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Result { .. })
    });
    assert!(matches!(
        result.kind,
        AuthenticationEventKind::Result { success: true, .. }
    ));
    assert!(!controller.locked());
    assert_eq!(calls.load(Ordering::Relaxed), 0);
}

#[test]
fn swipe_unlock_needs_an_established_absence_of_credentials() {
    for capability in [
        lock_capability::Capability::Pending,
        lock_capability::Capability::Unknown,
        lock_capability::Capability::Available,
    ] {
        let controller = AuthenticationController::with_backend(
            Box::new(FakeBackend {
                result: BackendResult::Success,
                calls: Arc::new(AtomicUsize::new(0)),
            }),
            None,
            false,
        )
        .unwrap();
        lock_unpoisoned(&controller.shared.state).account_credential = capability;
        assert!(controller.lock_automatically());
        controller.begin(false);
        wait_for_event(&controller, |event| {
            matches!(event.kind, AuthenticationEventKind::Prompt { .. })
        });
        assert!(controller.locked());
    }
}

#[test]
fn swipe_unlock_never_bypasses_a_pin_record() {
    for readable in [true, false] {
        let store = temporary_pin_store("swipe");
        write_quick_record(&store, "1234");
        if !readable {
            std::fs::write(store.path(), b"not a record").unwrap();
        }
        let path = store.path().to_owned();
        let controller = AuthenticationController::with_backend(
            Box::new(FakeBackend {
                result: BackendResult::Success,
                calls: Arc::new(AtomicUsize::new(0)),
            }),
            Some(store),
            false,
        )
        .unwrap();
        lock_unpoisoned(&controller.shared.state).account_credential =
            lock_capability::Capability::Unavailable;
        controller.lock();
        controller.begin(false);
        wait_for_event(&controller, |event| {
            matches!(event.kind, AuthenticationEventKind::Prompt { .. })
        });
        assert!(controller.locked());
        remove_pin_store(&pin::PinStore::at(path));
    }
}

#[test]
fn automatic_lock_requires_native_authentication() {
    let controller = AuthenticationController::with_backend(
        Box::new(UnavailableBackend {
            reason: "no PAM".into(),
        }),
        None,
        false,
    )
    .unwrap();
    lock_unpoisoned(&controller.shared.state).account_credential =
        lock_capability::Capability::Available;
    assert!(!controller.lock_automatically());
    assert!(!controller.locked());
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::new(AtomicUsize::new(0)),
        }),
        None,
        false,
    )
    .unwrap();
    assert!(controller.lock_automatically());
    assert!(controller.security_gate_locked());
}

pub(super) fn temporary_pin_store(name: &str) -> pin::PinStore {
    let directory = std::env::temp_dir().join(format!(
        "deniald-pin-{name}-{}-{:?}",
        std::process::id(),
        Instant::now()
    ));
    pin::PinStore::at(directory.join("denial/lock-pin"))
}

/// A record hashed with minimal Argon2 cost, so debug-build attempts finish
/// well inside `wait_for_event`'s deadline. Verification reads the cost from
/// the record, exactly as it does for records Settings writes.
pub(super) fn write_quick_record(store: &pin::PinStore, pin: &str) {
    use argon2::password_hash::{PasswordHasher, SaltString};
    let params = argon2::Params::new(8, 1, 1, None).unwrap();
    let hash = argon2::Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13, params)
        .hash_password(
            pin.as_bytes(),
            &SaltString::encode_b64(b"denial-test-salt").unwrap(),
        )
        .unwrap()
        .to_string();
    std::fs::create_dir_all(store.path().parent().unwrap()).unwrap();
    std::fs::write(
        store.path(),
        serde_json::json!({"version": 1, "length": pin.len(), "hash": hash}).to_string(),
    )
    .unwrap();
}

fn remove_pin_store(store: &pin::PinStore) {
    let _ = std::fs::remove_dir_all(store.path().parent().unwrap().parent().unwrap());
}

#[test]
fn begin_selects_the_password_only_on_request() {
    assert!(matches!(
        decode(&packet(KIND_BEGIN, 0, 0, b"")).unwrap(),
        AuthenticationCommand::Begin {
            password_only: false
        }
    ));
    assert!(matches!(
        decode(&packet(KIND_BEGIN, 0, BEGIN_PASSWORD, b"")).unwrap(),
        AuthenticationCommand::Begin {
            password_only: true
        }
    ));
    assert_eq!(
        decode(&packet(KIND_BEGIN, 0, 2, b"")).err().unwrap(),
        AuthenticationDecodeError::UnexpectedMetadata
    );
}

#[test]
fn pin_store_round_trips_private_records_and_rejects_bad_pins() {
    use std::os::unix::fs::PermissionsExt;
    let store = temporary_pin_store("store");
    assert!(store.load().unwrap().is_none());
    for invalid in [&b"123"[..], b"12a4", b"1234567890123", b""] {
        assert!(!pin::valid_pin(invalid));
        assert!(store.save(invalid).is_err());
    }
    // A PIN set before may have 4 to 12 digits; a new one has six.
    assert!(pin::valid_pin(b"1234") && store.save(b"1234").is_err());
    assert_eq!(store.save(b"482916").unwrap(), 6);
    let mode = std::fs::metadata(store.path())
        .unwrap()
        .permissions()
        .mode();
    assert_eq!(mode & 0o777, 0o600);
    let record = store.load().unwrap().expect("saved record");
    assert_eq!(record.length(), 6);
    assert!(record.verify(b"482916"));
    assert!(!record.verify(b"482917"));
    assert!(!record.verify(b"4829160"));
    store.clear().unwrap();
    assert!(store.load().unwrap().is_none());
    store.clear().unwrap();

    std::fs::write(
        store.path(),
        b"{\"version\":1,\"length\":6,\"hash\":\"plain\"}",
    )
    .unwrap();
    assert!(store.load().is_err());
    remove_pin_store(&store);
}

#[test]
fn pin_unlocks_without_the_password_backend_and_password_stays_available() {
    let store = temporary_pin_store("unlock");
    write_quick_record(&store, "2580");
    let calls = Arc::new(AtomicUsize::new(0));
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::clone(&calls),
        }),
        Some(store.clone()),
        false,
    )
    .unwrap();
    controller.lock();
    let credential = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Credential { .. })
    });
    assert_eq!(
        credential.kind,
        AuthenticationEventKind::Credential { pin_length: 4 }
    );
    assert_eq!(credential.encode()[6], KIND_CREDENTIAL);

    // The password path ignores the PIN entirely.
    controller.begin(true);
    let prompt = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Prompt { .. })
    });
    assert!(matches!(
        prompt.kind,
        AuthenticationEventKind::Prompt {
            style: PromptStyle::EchoOff,
            ..
        }
    ));
    controller.cancel(prompt.state.attempt_id);
    wait_for_event(&controller, |event| {
        matches!(
            event.kind,
            AuthenticationEventKind::Result {
                cancelled: true,
                ..
            }
        )
    });
    assert_eq!(calls.load(Ordering::Relaxed), 1);

    controller.begin(false);
    let prompt = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Prompt { .. })
    });
    let AuthenticationEventKind::Prompt {
        style: PromptStyle::Pin,
        sequence,
    } = prompt.kind
    else {
        panic!("expected a PIN prompt, got {:?}", prompt.kind);
    };
    assert_eq!(
        prompt.encode()[7] >> PROMPT_STYLE_SHIFT,
        PromptStyle::Pin as u8
    );
    assert!(controller.respond(
        prompt.state.attempt_id,
        sequence,
        SecureString::new(b"2580")
    ));
    let result = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Result { .. })
    });
    assert_eq!(
        result.kind,
        AuthenticationEventKind::Result {
            success: true,
            cancelled: false
        }
    );
    assert!(!controller.locked());
    assert_eq!(calls.load(Ordering::Relaxed), 1);
    remove_pin_store(&store);
}

#[test]
fn wrong_pin_fails_and_rate_limits_like_a_wrong_password() {
    let store = temporary_pin_store("wrong");
    write_quick_record(&store, "2580");
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::new(AtomicUsize::new(0)),
        }),
        Some(store.clone()),
        false,
    )
    .unwrap();
    controller.lock();
    controller.begin(false);
    let prompt = wait_for_event(&controller, |event| {
        matches!(
            event.kind,
            AuthenticationEventKind::Prompt {
                style: PromptStyle::Pin,
                ..
            }
        )
    });
    let AuthenticationEventKind::Prompt { sequence, .. } = prompt.kind else {
        unreachable!();
    };
    assert!(controller.respond(
        prompt.state.attempt_id,
        sequence,
        SecureString::new(b"0000")
    ));
    let result = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Result { .. })
    });
    assert_eq!(
        result.kind,
        AuthenticationEventKind::Result {
            success: false,
            cancelled: false
        }
    );
    assert!(result.state.locked);
    assert!(result.state.cooldown_ms > 0);
    remove_pin_store(&store);
}

#[test]
fn the_pin_check_confirms_only_the_pin() {
    let store = temporary_pin_store("check");
    let pin = |text: &str| SecureString::new(text.as_bytes());
    assert_eq!(
        pin::check_event(store.load().unwrap().as_ref(), &pin("482916")).unwrap()["event"],
        "wrong-pin"
    );
    write_quick_record(&store, "482916");
    let record = store.load().unwrap();
    for (attempt, event) in [
        ("482916", "confirmed"),
        ("482917", "wrong-pin"),
        ("4829", "wrong-pin"),
    ] {
        assert_eq!(
            pin::check_event(record.as_ref(), &pin(attempt)).unwrap()["event"],
            event
        );
    }
    remove_pin_store(&store);
}

#[test]
fn fingerprints_wait_for_the_first_typed_unlock_after_a_locked_start() {
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::new(AtomicUsize::new(0)),
        }),
        None,
        true,
    )
    .unwrap();
    {
        let mut state = lock_unpoisoned(&controller.shared.state);
        state.fingerprint_enabled = true;
        state.pin_length = 4;
        assert!(!state.fingerprint_allowed());
        assert!(state.fingerprint_after_typed());
        let event = credential_event(&controller.shared, &state);
        assert!(event.message.contains("fingerprint_after_typed"));
        state.fingerprint_rejections = FINGERPRINT_LIMIT;
    }
    controller.begin(true);
    let prompt = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Prompt { .. })
    });
    let AuthenticationEventKind::Prompt { sequence, .. } = prompt.kind else {
        unreachable!();
    };
    assert!(controller.respond(
        prompt.state.attempt_id,
        sequence,
        SecureString::new(b"correct horse")
    ));
    wait_for_event(&controller, |event| {
        matches!(
            event.kind,
            AuthenticationEventKind::Result { success: true, .. }
        )
    });
    let mut state = lock_unpoisoned(&controller.shared.state);
    // The unlock re-read the PIN record, which this test has none of.
    state.pin_length = 4;
    assert!(state.fingerprint_allowed());
    assert!(!state.fingerprint_after_typed());
}

#[test]
fn controller_combo_packets_validate_tokens_and_metadata() {
    let ok = packet(KIND_COMBO, 0, 0, b"AAUXL");
    let AuthenticationCommand::Combo { sequence } = decode(&ok).unwrap() else {
        panic!("expected combo command");
    };
    assert_eq!(sequence.as_bytes(), b"AAUXL");
    assert_eq!(
        decode(&packet(KIND_COMBO, 0, 0, b"AA")).err().unwrap(),
        AuthenticationDecodeError::InvalidCombo
    );
    assert_eq!(
        decode(&packet(KIND_COMBO, 0, 0, b"AAAZ")).err().unwrap(),
        AuthenticationDecodeError::InvalidCombo
    );
    assert_eq!(
        decode(&packet(KIND_COMBO, 1, 0, b"AAUXL")).err().unwrap(),
        AuthenticationDecodeError::UnexpectedMetadata
    );
}

fn temporary_combo_store(name: &str) -> (combo::ComboStore, std::path::PathBuf) {
    let directory = std::env::temp_dir().join(format!(
        "deniald-combo-{name}-{}-{:?}",
        std::process::id(),
        Instant::now()
    ));
    let path = directory.join("denial/lock-combo");
    (combo::ComboStore::at(path.clone()), path)
}

fn write_quick_combo(path: &std::path::Path, sequence: &str) {
    use argon2::password_hash::{PasswordHasher, SaltString};
    let params = argon2::Params::new(8, 1, 1, None).unwrap();
    let hash = argon2::Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13, params)
        .hash_password(
            sequence.as_bytes(),
            &SaltString::encode_b64(b"denial-combo-test").unwrap(),
        )
        .unwrap()
        .to_string();
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(
        path,
        serde_json::json!({"version": 1, "length": sequence.len(), "hash": hash}).to_string(),
    )
    .unwrap();
}

fn wait_for_combo_length(controller: &AuthenticationController, expected: u32) {
    let deadline = Instant::now() + Duration::from_secs(2);
    loop {
        if lock_unpoisoned(&controller.shared.state).combo_length == expected {
            return;
        }
        assert!(Instant::now() < deadline, "combo length was not loaded");
        thread::yield_now();
    }
}

#[test]
fn combo_store_round_trips_private_records_and_rejects_bad_patterns() {
    let (store, path) = temporary_combo_store("store");
    assert!(store.load().unwrap().is_none());
    for invalid in [&b"AAA"[..], b"AAAAAAZ", b"AAAAAAAAAAAAA", b""] {
        assert!(!combo::valid_combo(invalid));
        assert!(store.save(invalid).is_err());
    }
    assert!(combo::valid_combo(b"AAUXPO"));
    assert_eq!(store.save(b"AAUXL").unwrap(), 5);
    let record = store.load().unwrap().unwrap();
    assert_eq!(record.length(), 5);
    assert!(record.verify(b"AAUXL"));
    assert!(!record.verify(b"AAUXX"));
    assert!(!record.verify(b"AAUX"));
    store.clear().unwrap();
    assert!(store.load().unwrap().is_none());
    let _ = std::fs::remove_dir_all(path.parent().unwrap().parent().unwrap());
}

#[test]
fn controller_combo_unlocks_and_wrong_pattern_rate_limits() {
    let (store, path) = temporary_combo_store("unlock");
    write_quick_combo(&path, "AAUXL");
    let controller = AuthenticationController::with_stores(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::new(AtomicUsize::new(0)),
        }),
        None,
        Some(store),
        true,
    )
    .unwrap();
    wait_for_combo_length(&controller, 5);
    controller
        .handle_packet(&packet(KIND_COMBO, 0, 0, b"BBBB"))
        .unwrap();
    let failed = wait_for_event(&controller, |event| {
        matches!(
            event.kind,
            AuthenticationEventKind::Result { success: false, .. }
        )
    });
    assert!(controller.locked());
    assert!(failed.message.contains("Authentication failed"));
    assert!(
        lock_unpoisoned(&controller.shared.state)
            .cooldown_until
            .is_some()
    );

    let (store, path) = temporary_combo_store("success");
    write_quick_combo(&path, "AAUXL");
    let controller = AuthenticationController::with_stores(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::new(AtomicUsize::new(0)),
        }),
        None,
        Some(store),
        true,
    )
    .unwrap();
    wait_for_combo_length(&controller, 5);
    controller
        .handle_packet(&packet(KIND_COMBO, 0, 0, b"AAUXL"))
        .unwrap();
    wait_for_event(&controller, |event| {
        matches!(
            event.kind,
            AuthenticationEventKind::Result { success: true, .. }
        )
    });
    assert!(!controller.locked());
    let _ = std::fs::remove_dir_all(path.parent().unwrap().parent().unwrap());
}

#[test]
fn controller_combo_supersedes_a_pending_pin_prompt() {
    let pin_store = temporary_pin_store("combo-prompt");
    write_quick_record(&pin_store, "123456");
    let (combo_store, combo_path) = temporary_combo_store("prompt");
    write_quick_combo(&combo_path, "AAUXL");
    let controller = AuthenticationController::with_stores(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::new(AtomicUsize::new(0)),
        }),
        Some(pin_store.clone()),
        Some(combo_store),
        true,
    )
    .unwrap();
    wait_for_combo_length(&controller, 5);
    controller.begin(false);
    wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Prompt { .. })
    });
    controller
        .handle_packet(&packet(KIND_COMBO, 0, 0, b"AAUXL"))
        .unwrap();
    wait_for_event(&controller, |event| {
        matches!(
            event.kind,
            AuthenticationEventKind::Result { success: true, .. }
        )
    });
    assert!(!controller.locked());
    remove_pin_store(&pin_store);
    let _ = std::fs::remove_dir_all(combo_path.parent().unwrap().parent().unwrap());
}

#[test]
fn controller_combo_does_not_supersede_an_in_flight_attempt() {
    let (combo_store, combo_path) = temporary_combo_store("inflight");
    write_quick_combo(&combo_path, "AAUXL");
    let entered = Arc::new((std::sync::Mutex::new(false), std::sync::Condvar::new()));
    let release = Arc::new((std::sync::Mutex::new(false), std::sync::Condvar::new()));
    let controller = AuthenticationController::with_stores(
        Box::new(BlockingAccountBackend {
            entered: Arc::clone(&entered),
            release: Arc::clone(&release),
        }),
        None,
        Some(combo_store),
        true,
    )
    .unwrap();
    wait_for_combo_length(&controller, 5);
    controller
        .handle_packet(&packet(KIND_COMBO, 0, 0, b"AAUXL"))
        .unwrap();
    wait_for_flag(&entered);
    controller
        .handle_packet(&packet(KIND_COMBO, 0, 0, b"BBBB"))
        .unwrap();
    {
        let (lock, condition) = &*release;
        *lock.lock().unwrap() = true;
        condition.notify_all();
    }
    let result = wait_for_event(&controller, |event| {
        matches!(event.kind, AuthenticationEventKind::Result { .. })
    });
    assert!(
        matches!(
            result.kind,
            AuthenticationEventKind::Result { success: true, .. }
        ),
        "in-flight attempt was replaced: {}",
        result.message
    );
    assert!(!controller.locked());
    let _ = std::fs::remove_dir_all(combo_path.parent().unwrap().parent().unwrap());
}

#[test]
fn a_session_started_unlocked_allows_fingerprints_at_once() {
    let controller = AuthenticationController::with_backend(
        Box::new(FakeBackend {
            result: BackendResult::Success,
            calls: Arc::new(AtomicUsize::new(0)),
        }),
        None,
        false,
    )
    .unwrap();
    let mut state = lock_unpoisoned(&controller.shared.state);
    state.fingerprint_enabled = true;
    state.pin_length = 4;
    assert!(state.fingerprint_allowed());
}

/// Records the PINs passed on, and how the session stood then.
struct KeyringBackend {
    pins: Arc<Mutex<Vec<Vec<u8>>>>,
}

impl AuthenticationBackend for KeyringBackend {
    fn available(&self) -> bool {
        true
    }

    fn unavailable_reason(&self) -> String {
        String::new()
    }

    fn validate_account(&self) -> Result<(), String> {
        Ok(())
    }

    fn authenticate(
        &mut self,
        _username: &str,
        _conversation: &mut dyn FnMut(PromptStyle, &str) -> Option<SecureString>,
        _cancelled: &dyn Fn() -> bool,
    ) -> BackendResult {
        BackendResult::Failure
    }

    fn takes_pins(&self) -> bool {
        true
    }

    fn pass_on_pin(&self, _username: &str, pin: &SecureString) {
        self.pins.lock().unwrap().push(pin.as_bytes().to_vec());
    }
}

#[test]
fn only_a_pin_that_unlocks_is_passed_on() {
    let store = temporary_pin_store("passed-on");
    write_quick_record(&store, "2580");
    let pins = Arc::new(Mutex::new(Vec::new()));
    let controller = AuthenticationController::with_backend(
        Box::new(KeyringBackend {
            pins: Arc::clone(&pins),
        }),
        Some(store.clone()),
        true,
    )
    .unwrap();
    for (typed, unlocks) in [(b"0000", false), (b"2580", true)] {
        // The wrong PIN's cooldown is not what this test is about.
        lock_unpoisoned(&controller.shared.state).cooldown_until = None;
        controller.begin(false);
        let prompt = wait_for_event(&controller, |event| {
            matches!(event.kind, AuthenticationEventKind::Prompt { .. })
        });
        let AuthenticationEventKind::Prompt { sequence, .. } = prompt.kind else {
            unreachable!();
        };
        assert!(controller.respond(prompt.state.attempt_id, sequence, SecureString::new(typed)));
        let result = wait_for_event(&controller, |event| {
            matches!(event.kind, AuthenticationEventKind::Result { .. })
        });
        assert_eq!(
            result.kind,
            AuthenticationEventKind::Result {
                success: unlocks,
                cancelled: false
            }
        );
    }
    // Dropping the controller joins its worker.
    drop(controller);
    assert_eq!(*pins.lock().unwrap(), [b"2580".to_vec()]);
    remove_pin_store(&store);
}
