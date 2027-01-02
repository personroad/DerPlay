use oxp_clink::{
    protocol::AuthIdentity, ClinkAddresses, ClinkListener, ClinkOutput, ClinkState, PinProvider,
    Result, StaticClinkLink, TrustStore,
};
use oxp_core::model::{
    AudioCodec, AudioFormat, AudioPacket, AudioRole, ControlEvent, MicRequest, Origin, OutputCapabilities, OutputSink, OutputStats, SessionPhase, SessionState,
    VideoCodec, VideoFormat, VideoFrame,
};
use serde_json::{json, Value};
use std::{
    collections::VecDeque,
    ffi::{c_char, CStr},
    fs::{self, OpenOptions},
    io::{self, Write},
    net::Ipv4Addr,
    os::unix::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    slice,
    sync::{Arc, Condvar, Mutex},
    time::Duration,
};

const SESSION_ID: i64 = 1;

// The close timeout is not evidence that the old lifecycle has exited.
// Keep the native owner until await_closed succeeds, and serialize close/open
// across callers. Do not create a new connection while a prior one retires.
static RETIRING: Mutex<Vec<Box<Session>>> = Mutex::new(Vec::new());

struct Session {
    output: ClinkOutput,
    events: Arc<Events>,
}

#[derive(Default)]
struct Events {
    queue: Mutex<VecDeque<Vec<u8>>>,
    pairing: Mutex<Pairing>,
    reply_ready: Condvar,
}

#[derive(Default)]
struct Pairing {
    pending: bool,
    cancelled: bool,
    reply: Option<String>,
}

impl Events {
    fn emit(&self, value: Value) {
        let mut queue = self.queue.lock().unwrap();
        if queue.len() == 128 {
            queue.pop_front();
        }
        queue.push_back(value.to_string().into_bytes());
    }

    fn ask(&self, kind: &str) -> Option<String> {
        let mut pairing = self.pairing.lock().unwrap();
        if pairing.cancelled {
            return None;
        }
        pairing.pending = true;
        self.emit(json!({"type": kind}));
        let (mut pairing, _) = self
            .reply_ready
            .wait_timeout_while(pairing, Duration::from_secs(120), |p| {
                p.reply.is_none() && !p.cancelled
            })
            .unwrap();
        pairing.pending = false;
        pairing.reply.take()
    }
}

impl PinProvider for Events {
    fn request_pin(&self, _: &str) -> Option<String> {
        self.ask("pin")
            .filter(|s| s.len() == 6 && s.bytes().all(|b| b.is_ascii_digit()))
    }

    fn confirm_pairing(&self, _: &str) -> bool {
        self.ask("confirm").as_deref() == Some("approve")
    }

    fn pin_incorrect(&self, _: &str) {
        self.emit(json!({"type": "pin-incorrect"}));
    }

    fn cancel(&self) {
        self.pairing.lock().unwrap().cancelled = true;
        self.reply_ready.notify_all();
    }
}

impl ClinkListener for Events {
    fn state(&self, state: ClinkState) {
        self.emit(json!({"type": "state", "value": format!("{state:?}")}));
    }

    fn error(&self, error: &str) {
        let message: String = error.chars().take(240).collect();
        self.emit(json!({"type": "error", "message": message}));
    }
}

impl OutputSink for Events {
    fn capabilities(&self, _: OutputCapabilities) {}
    fn stats(&self, _: OutputStats) {}
    fn request_restart(&self, _: Origin) {
        self.emit(json!({"type": "keyframe"}));
    }

    fn control(&self, event: ControlEvent) {
        match event {
            ControlEvent::Touch {
                screen: 0,
                contacts,
                ..
            } => self.emit(json!({
                "type": "touch",
                "points": contacts.iter().filter(|p| p.pressed)
                    .map(|p| json!([p.id, p.x, p.y])).collect::<Vec<_>>(),
            })),
            ControlEvent::Key {
                code, down: true, ..
            } => {
                self.emit(json!({"type": "key", "code": code.wire_code()}));
            }
            ControlEvent::MicPacket { stream, data, .. } if data.len() <= 1920 => {
                self.emit(json!({"type": "mic", "stream": stream, "data": data.as_ref()}));
            }
            ControlEvent::KeyFrameRequest { screen: 0, .. } => {
                self.emit(json!({"type": "keyframe"}));
            }
            _ => {}
        }
    }
}

struct FileTrust(PathBuf);

fn read(path: &Path) -> io::Result<Option<Vec<u8>>> {
    match fs::read(path) {
        Ok(bytes) => Ok(Some(bytes)),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error),
    }
}

fn write(path: &Path, data: &[u8]) -> io::Result<()> {
    let stage = path.with_extension("tmp");
    let mut file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&stage)?;
    file.write_all(data)?;
    file.sync_all()?;
    fs::rename(stage, path)
}

impl FileTrust {
    fn peer(&self, id: &str) -> Result<PathBuf> {
        let address: Ipv4Addr = id.parse()?;
        Ok(self.0.join(format!("peer-{address}.bin")))
    }
}

impl TrustStore for FileTrust {
    fn load_identity(&self) -> Result<Option<AuthIdentity>> {
        let Some(bytes) = read(&self.0.join("identity.bin"))? else {
            return Ok(None);
        };
        let length = usize::from(*bytes.first().ok_or("Missing CarLink identity")?);
        let private = bytes.get(1..1 + length).ok_or("Invalid CarLink identity")?;
        Ok(Some(AuthIdentity::new(private, &bytes[1 + length..])?))
    }

    fn save_identity(&self, identity: &AuthIdentity) -> Result<()> {
        let private = identity.pkcs8()?;
        let mut bytes = vec![u8::try_from(private.len())?];
        bytes.extend(private);
        bytes.extend(identity.public_key());
        Ok(write(&self.0.join("identity.bin"), &bytes)?)
    }

    fn load_peer_key(&self, id: &str) -> Result<Option<Vec<u8>>> {
        Ok(read(&self.peer(id)?)?)
    }

    fn save_peer_key(&self, id: &str, key: &[u8]) -> Result<()> {
        Ok(write(&self.peer(id)?, key)?)
    }

    fn forget_peer(&self, id: &str) -> Result<()> {
        match fs::remove_file(self.peer(id)?) {
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
            result => Ok(result?),
        }
    }
}

fn start(head_unit: &str, local: &str, trust_dir: &Path) -> Result<Session> {
    fs::create_dir_all(trust_dir)?;
    let events = Arc::new(Events::default());
    let link = Arc::new(StaticClinkLink(ClinkAddresses::new(
        head_unit.parse()?,
        local.parse()?,
    )));
    let output = ClinkOutput::new(link, events.clone(), Arc::new(FileTrust(trust_dir.into())))?
        .with_listener(events.clone());
    output.open(events.clone())?;
    output.on_session(&SessionState {
        id: SESSION_ID,
        phase: SessionPhase::Active,
        reason: None,
    });
    Ok(Session { output, events })
}

// Swift calls every entry point on its receiver queue. The Rust workers only share Events.
#[no_mangle]
unsafe extern "C" fn cw_clink_open(
    head_unit: *const c_char,
    local: *const c_char,
    directory: *const c_char,
) -> *mut Session {
    let mut retiring = RETIRING.lock().unwrap();
    retiring.retain(|session| !session.output.await_closed(Duration::ZERO));
    if !retiring.is_empty() {
        return std::ptr::null_mut();
    }
    let session = (|| {
        let head = CStr::from_ptr(head_unit).to_str()?;
        let local = CStr::from_ptr(local).to_str()?;
        let dir = CStr::from_ptr(directory).to_str()?;
        start(head, local, Path::new(dir))
    })();
    session.map_or(std::ptr::null_mut(), |session| {
        Box::into_raw(Box::new(session))
    })
}

#[no_mangle]
unsafe extern "C" fn cw_clink_format(
    session: &Session,
    config: *const u8,
    length: usize,
    fps: u32,
) -> bool {
    let bytes = slice::from_raw_parts(config, length);
    match VideoFormat::create(0, VideoCodec::H264, Arc::from(bytes), Some(fps.into())) {
        Ok(format) => {
            session.output.on_video_format(0, Some(Arc::new(format)));
            true
        }
        Err(_) => false,
    }
}

#[no_mangle]
unsafe extern "C" fn cw_clink_video(
    session: &Session,
    bytes: *const u8,
    length: usize,
    pts: i64,
    key: bool,
) {
    session.output.on_video_frame(VideoFrame {
        data: Arc::from(slice::from_raw_parts(bytes, length)),
        screen: 0,
        session: SESSION_ID,
        pts_us: pts,
        key_frame: key,
        received_at_nanos: oxp_core::monotonic_nanos(),
    });
}

// Local Swift ABI only; no changes to CarLink protocol fields or existing event queue.
#[no_mangle]
unsafe extern "C" fn cw_clink_picture_snapshot(
    session: &Session, codec: *mut u32, width: *mut u32, height: *mut u32, fps: *mut f64,
) -> bool {
    if codec.is_null() || width.is_null() || height.is_null() || fps.is_null() {
        return false;
    }
    let Some(picture) = session.output.picture_snapshot() else { return false; };
    *codec = match picture.format.codec { VideoCodec::H264 => 264, VideoCodec::H265 => 265 };
    *width = picture.format.width;
    *height = picture.format.height;
    *fps = picture.fps.unwrap_or(-1.0);
    true
}

#[no_mangle]
extern "C" fn cw_clink_aac_format(session: &Session) {
    session.output.on_audio_format(0, Some(Arc::new(AudioFormat {
        stream: 0,
        role: AudioRole::Media,
        codec: AudioCodec::AacLc,
        sample_rate: 48_000,
        channels: 2,
        config: Some(Arc::from([0x11, 0x90])),
    })));
}

#[no_mangle]
unsafe extern "C" fn cw_clink_aac(
    session: &Session,
    bytes: *const u8,
    length: usize,
    pts: i64,
) {
    if bytes.is_null() || !(1..=8184).contains(&length) {
        return;
    }
    session.output.on_audio_packet(AudioPacket {
        stream: 0,
        session: SESSION_ID,
        pts_us: pts,
        data: Arc::from(slice::from_raw_parts(bytes, length)),
    });
}

#[no_mangle]
extern "C" fn cw_clink_voice_format(
    session: &Session, stream: u32, sample_rate: u32, channels: u8, telephony: bool,
) {
    let format = ((8_000..=48_000).contains(&sample_rate) && (1..=2).contains(&channels)).then(|| {
        Arc::new(AudioFormat {
            stream,
            role: if telephony { AudioRole::Telephony } else { AudioRole::Voice },
            codec: AudioCodec::PcmS16le,
            sample_rate: sample_rate.into(),
            channels: channels.into(),
            config: None,
        })
    });
    session.output.on_audio_format(stream, format);
}

#[no_mangle]
unsafe extern "C" fn cw_clink_voice_packet(
    session: &Session, stream: u32, bytes: *const u8, length: usize, pts: i64,
) {
    if bytes.is_null() || !(1..=16_384).contains(&length) {
        return;
    }
    session.output.on_audio_packet(AudioPacket {
        stream,
        session: SESSION_ID,
        pts_us: pts,
        data: Arc::from(slice::from_raw_parts(bytes, length)),
    });
}

#[no_mangle]
extern "C" fn cw_clink_request_mic(session: &Session, stream: u32, sample_rate: u32) {
    let request = ((8_000..=48_000).contains(&sample_rate) && sample_rate % 50 == 0)
        .then_some(MicRequest {
            stream,
            codec: AudioCodec::PcmS16le,
            sample_rate,
            channels: 1,
            frame_ms: 20,
        });
    session.output.on_microphone(stream, request);
}

#[no_mangle]
unsafe extern "C" fn cw_clink_poll(session: &Session, target: *mut u8, capacity: usize) -> usize {
    let Some(event) = session.events.queue.lock().unwrap().pop_front() else {
        return 0;
    };
    if event.len() > capacity {
        return 0;
    }
    std::ptr::copy_nonoverlapping(event.as_ptr(), target, event.len());
    event.len()
}

#[no_mangle]
unsafe extern "C" fn cw_clink_reply(session: &Session, value: *const c_char) {
    let mut pairing = session.events.pairing.lock().unwrap();
    if pairing.pending && !pairing.cancelled && pairing.reply.is_none() {
        pairing.reply = Some(CStr::from_ptr(value).to_string_lossy().into_owned());
        session.events.reply_ready.notify_all();
    }
}

#[no_mangle]
unsafe extern "C" fn cw_clink_close(session: *mut Session) {
    let mut retiring = RETIRING.lock().unwrap();
    let session = Box::from_raw(session);
    session.events.cancel();
    session.output.close();
    retiring.retain(|old| !old.output.await_closed(Duration::ZERO));
    if !session.output.await_closed(Duration::from_secs(3)) {
        retiring.push(session);
    }
}

#[cfg(test)]
mod picture_tests {
    use oxp_clink::{media::{PictureEvidence, RtpSender, RtpUnit, RtpWrite}, Result};
    use oxp_core::model::VideoCodec;
    use std::{sync::{Arc, Mutex, mpsc, atomic::{AtomicBool, AtomicUsize, Ordering}}, thread, time::{Duration, Instant}};

    fn format(revision: u64) -> PictureEvidence {
        PictureEvidence { revision, codec: VideoCodec::H264, width: 1280, height: 720 }
    }
    fn unit(picture: Option<PictureEvidence>) -> RtpUnit {
        let mut u = RtpUnit::default();
        u.clear(0, 0, 1);
        for _ in 0..15 { u.append(&[0x47; 188]); }
        assert_eq!(u.packet_count(), 3);
        u.observe_picture(picture);
        u
    }
    fn worker(wait: Duration) -> (Arc<RtpSender>, Arc<AtomicBool>, thread::JoinHandle<()>) {
        let sender = Arc::new(RtpSender::new(wait).unwrap());
        let active = Arc::new(AtomicBool::new(true));
        let (s, a) = (sender.clone(), active.clone());
        let handle = thread::spawn(move || s.run(|| a.load(Ordering::Acquire)));
        (sender, active, handle)
    }
    #[test]
    fn only_full_picture_writes_are_observed() {
        let (sender, active, handle) = worker(Duration::from_secs(5));
        let ok: RtpWrite = Arc::new(|_| Ok(true));
        assert!(sender.picture_snapshot(1).is_none());
        sender.submit(unit(None), ok.clone()).unwrap().unwrap(); // audio/placeholder
        assert!(sender.picture_snapshot(1).is_none());
        let calls = AtomicUsize::new(0);
        let partial: RtpWrite = Arc::new(move |_| Ok(calls.fetch_add(1, Ordering::Relaxed) == 0));
        sender.submit(unit(Some(format(1))), partial).unwrap().unwrap();
        assert!(sender.picture_snapshot(1).is_none());
        let u = sender.submit(unit(Some(format(1))), ok.clone()).unwrap().unwrap();
        let first = sender.picture_snapshot(1).unwrap();
        assert_eq!(first.format, format(1));
        assert!(first.fps.is_none());
        assert!(sender.picture_snapshot(2).is_none());
        // Reusing the media unit cannot transfer a prior picture's metadata to audio.
        let mut u = u;
        u.clear(1, 3, 1);
        u.append(&[0x47; 188]);
        sender.submit(u, ok.clone()).unwrap().unwrap();
        assert_eq!(sender.picture_snapshot(1).unwrap(), first);
        let changed = PictureEvidence { codec: VideoCodec::H265, width: 1920, height: 1080, ..format(2) };
        sender.submit(unit(Some(changed)), ok).unwrap().unwrap();
        assert_eq!(sender.picture_snapshot(2).unwrap().format, changed);
        assert!(sender.picture_snapshot(1).is_none());
        let fail: RtpWrite = Arc::new(|_| -> Result<bool> { Err("test write failure".into()) });
        assert!(sender.submit(unit(Some(format(3))), fail).is_err());
        assert!(sender.picture_snapshot(3).is_none());
        active.store(false, Ordering::Release);
        handle.join().unwrap();
    }
    #[test]
    fn late_picture_is_observed_only_after_last_packet() {
        let (sender, active, handle) = worker(Duration::from_millis(50));
        let (release, gate) = mpsc::channel::<()>();
        let gate = Mutex::new(gate);
        let write: RtpWrite = Arc::new(move |_| -> Result<bool> {
            gate.lock().unwrap().recv_timeout(Duration::from_secs(5)).map_err(|_| "gate timeout")?;
            Ok(true)
        });
        assert!(sender.submit(unit(Some(format(7))), write).unwrap().is_none());
        release.send(()).unwrap(); release.send(()).unwrap();
        assert!(sender.picture_snapshot(7).is_none());
        release.send(()).unwrap();
        let deadline = Instant::now() + Duration::from_secs(5);
        loop {
            if sender.reclaim().unwrap().is_some() { break; }
            assert!(Instant::now() < deadline);
            thread::sleep(Duration::from_millis(1));
        }
        assert_eq!(sender.picture_snapshot(7).unwrap().format, format(7));
        assert!(sender.picture_snapshot(8).is_none());
        active.store(false, Ordering::Release);
        handle.join().unwrap();
    }
    #[test]
    fn measured_fps_uses_completed_pictures_and_expires() {
        let (sender, active, handle) = worker(Duration::from_secs(5));
        let ok: RtpWrite = Arc::new(|_| Ok(true));
        sender.submit(unit(Some(format(1))), ok.clone()).unwrap().unwrap();
        thread::sleep(Duration::from_millis(1050));
        sender.submit(unit(None), ok.clone()).unwrap().unwrap();
        sender.submit(unit(Some(format(1))), ok).unwrap().unwrap();
        let fps = sender.picture_snapshot(1).unwrap().fps.unwrap();
        assert!(fps > 0.0 && fps <= 1.0, "only one completed picture in window: {fps}");
        thread::sleep(Duration::from_millis(2050));
        assert!(sender.picture_snapshot(1).is_none());
        active.store(false, Ordering::Release);
        handle.join().unwrap();
    }
}
