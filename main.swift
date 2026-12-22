import AVFoundation
import Cocoa
import ScreenCaptureKit

let fm = FileManager.default
let movies = fm.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Cliplet")
struct Failure: LocalizedError {
  var errorDescription: String?
  init(_ message: String) { errorDescription = message }
}
func run(_ tool: String, _ args: [String]) throws -> String {
  let p = Process()
  let out = Pipe()
  p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/" + tool)
  p.arguments = args
  p.standardOutput = out
  p.standardError = FileHandle.nullDevice
  p.standardInput = FileHandle.nullDevice
  try p.run()
  let data = out.fileHandleForReading.readDataToEndOfFile()
  p.waitUntilExit()
  guard p.terminationStatus == 0 else {
    throw Failure("\(tool) failed. The original has been kept.")
  }
  return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
func compress(_ source: URL, _ limit: Int) throws -> URL {
  let duration = try run(
    "ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", source.path])
  guard let seconds = Double(duration), seconds.isFinite, seconds > 0 else {
    throw Failure("No video duration")
  }
  let ext = limit == 0 ? "gif" : "mp4"
  let final = source.deletingPathExtension().deletingPathExtension().appendingPathExtension(ext)
  let temp = source.deletingLastPathComponent().appendingPathComponent(
    ".\(UUID().uuidString).\(ext)")
  defer { try? fm.removeItem(at: temp) }
  let maxBytes = limit == 0 ? 9_000_000 : limit
  var rate = min(6500, max(150, Int(Double(maxBytes) * 0.00745 / seconds) - 128))
  for i in 0..<4 {
    try? fm.removeItem(at: temp)
    var args = ["-nostdin", "-v", "error", "-i", source.path, "-map_metadata", "-1"]
    if limit == 0 {
      let size = [720, 540, 400, 280][i]
      let fps = [16, 14, 12, 10][i]
      args += [
        "-filter_complex",
        "fps=\(fps),scale=w='min(iw,\(size))':h='min(ih,\(size))':force_original_aspect_ratio=decrease:flags=lanczos,split[a][b];[a]palettegen=max_colors=160[p];[b][p]paletteuse=dither=bayer",
        "-an", "-loop", "0",
      ]
    } else {
      let side = rate < 800 ? 854 : (rate < 1900 ? 1280 : 1920)
      args += [
        "-map", "0:v:0", "-map", "0:a:0?", "-vf",
        "scale=w='min(iw,\(side))':h='min(ih,\(side))':force_original_aspect_ratio=decrease:force_divisible_by=2,setsar=1",
        "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p", "-b:v", "\(rate)k",
        "-maxrate", "\(rate)k", "-bufsize", "\(rate)k", "-c:a", "aac", "-b:a", "112k", "-movflags",
        "+faststart",
      ]
    }
    _ = try run("ffmpeg", args + [temp.path])
    let size = try fm.attributesOfItem(atPath: temp.path)[.size] as! NSNumber
    if size.intValue > 0 && size.intValue <= maxBytes {
      try fm.moveItem(at: temp, to: final)
      return final
    }
    rate = max(100, Int(Double(rate) * 0.85 * Double(maxBytes) / max(1, size.doubleValue)))
  }
  throw Failure("Couldn't fit the clip. Try a shorter recording.")
}
func crop(_ r: CGRect, on screen: CGRect, scale: CGFloat) throws -> (CGRect, Int, Int) {
  guard screen.contains(r), r.width >= 32, r.height >= 32 else {
    throw Failure("Keep the whole frame on one display.")
  }
  let k = min(scale, 1920 / max(r.width, r.height))
  return (
    CGRect(x: r.minX - screen.minX, y: screen.maxY - r.maxY, width: r.width, height: r.height),
    Int(r.width * k / 2) * 2, Int(r.height * k / 2) * 2
  )
}
class Frame: NSView {
  override var mouseDownCanMoveWindow: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.black.withAlphaComponent(0.05).setFill()
    bounds.fill()
    NSColor.systemPurple.setStroke()
    let line = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
    line.lineWidth = 2
    line.stroke()
  }
}
final class Cliplet: NSObject, NSApplicationDelegate, NSWindowDelegate, SCRecordingOutputDelegate,
  SCStreamDelegate
{
  let panel = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 720, height: 455),
    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
  let frame = Frame(), controls = NSStackView(), button = NSButton(),
    sound = NSButton(checkboxWithTitle: "System audio", target: nil, action: nil),
    format = NSPopUpButton(), hint = NSTextField(labelWithString: "")
  var item: NSStatusItem!, stream: SCStream?, output: SCRecordingOutput?, raw: URL?, timer: Timer?
  enum State { case idle, starting, running, stopping, saving }
  var state = State.idle, limit = 9_000_000, tick = 0
  func applicationDidFinishLaunching(_ n: Notification) {
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .floating
    panel.delegate = self
    panel.isReleasedWhenClosed = false
    panel.isMovableByWindowBackground = true
    panel.contentMinSize = NSSize(width: 465, height: 115)
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    panel.center()
    panel.setFrameAutosaveName("ClipletFrame")
    let root = panel.contentView!
    controls.orientation = .horizontal
    controls.spacing = 10
    controls.wantsLayer = true
    controls.layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
    controls.appearance = NSAppearance(named: .darkAqua)
    controls.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
    button.title = "● Record"
    button.bezelStyle = .rounded
    button.target = self
    button.action = #selector(act)
    button.keyEquivalent = "\r"
    format.addItems(withTitles: ["MP4 · 9 MB", "MP4 · 5 MB", "GIF · silent"])
    format.target = self
    format.action = #selector(changed)
    sound.state = .on
    for c in [button, format, sound, hint] as [NSView] { controls.addArrangedSubview(c) }
    for v in [frame, controls] as [NSView] {
      root.addSubview(v)
      v.translatesAutoresizingMaskIntoConstraints = false
      v.leadingAnchor.constraint(equalTo: root.leadingAnchor).isActive = true
      v.trailingAnchor.constraint(equalTo: root.trailingAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      frame.topAnchor.constraint(equalTo: root.topAnchor),
      frame.bottomAnchor.constraint(equalTo: controls.topAnchor),
      controls.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      controls.heightAnchor.constraint(equalToConstant: 42),
    ])
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.target = self
    item.button?.action = #selector(act)
    reset()
    panel.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func windowDidResize(_ notification: Notification) { if state == .idle { sizeHint() } }
  func sizeHint() {
    hint.stringValue = "\(Int(frame.bounds.width)-4) × \(Int(frame.bounds.height)-4)"
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if state == .idle { NSApp.terminate(nil) } else if state == .running { stop() }
    return false
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if state == .running { stop() }
    return state == .idle ? .terminateNow : .terminateCancel
  }
  @objc func changed() { sound.isEnabled = state == .idle && format.indexOfSelectedItem != 2 }
  func reset() {
    timer?.invalidate()
    timer = nil
    output = nil
    stream = nil
    raw = nil
    state = .idle
    tick = 0
    panel.title = "Cliplet · Move and resize the frame · 60 s max"
    button.isEnabled = true
    button.title = "● Record"
    format.isEnabled = true
    changed()
    sizeHint()
    item.button?.title = "▣"
    panel.orderFront(nil)
  }
  func fail(_ e: Error) {
    let saved = raw.flatMap { fm.fileExists(atPath: $0.path) ? $0.path : nil }
    reset()
    let a = NSAlert()
    a.messageText = "Cliplet"
    a.informativeText = e.localizedDescription + (saved.map { "\nRecording retained: " + $0 } ?? "")
    a.runModal()
  }
  @objc func act(_ sender: AnyObject) {
    if state == .running {
      stop()
      return
    }
    guard state == .idle else { return }
    if sender === item.button {
      panel.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    state = .starting
    button.isEnabled = false
    format.isEnabled = false
    let audio = sound.isEnabled && sound.state == .on
    sound.isEnabled = false
    limit = [9_000_000, 5_000_000, 0][format.indexOfSelectedItem]
    panel.title = "Preparing… Stop from the menu bar"
    Task { @MainActor in
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(
          false, onScreenWindowsOnly: true)
        guard let screen = panel.screen,
          let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
          let display = content.displays.first(where: { $0.displayID == id.uint32Value })
        else { throw Failure("Display unavailable") }
        let box = panel.convertToScreen(frame.convert(frame.bounds.insetBy(dx: 2, dy: 2), to: nil))
        let (rect, w, h) = try crop(box, on: screen.frame, scale: screen.backingScaleFactor)
        let filter = SCContentFilter(
          display: display,
          excludingApplications: content.applications.filter { $0.processID == getpid() },
          exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = rect
        cfg.width = w
        cfg.height = h
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        cfg.showsCursor = false
        cfg.capturesAudio = audio
        cfg.captureMicrophone = false
        cfg.excludesCurrentProcessAudio = true
        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try fm.createDirectory(at: movies, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(
          of: ":", with: "-")
        let url = movies.appendingPathComponent(
          "Clip \(stamp) \(UUID().uuidString.prefix(4)).original.mp4")
        let rec = SCRecordingOutputConfiguration()
        rec.outputURL = url
        rec.outputFileType = .mp4
        rec.videoCodecType = .h264
        let out = SCRecordingOutput(configuration: rec, delegate: self)
        try s.addRecordingOutput(out)
        raw = url
        stream = s
        output = out
        panel.orderOut(nil)
        item.button?.title = "Starting…"
        try await s.startCapture()
        guard stream === s && state == .starting else { return }
        state = .running
        item.button?.title = "🔴 Stop 0s"
        let clock = Timer(
          timeInterval: 1, target: self, selector: #selector(update(_:)), userInfo: nil,
          repeats: true)
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
      } catch { if state == .starting { fail(error) } }
    }
  }
  @objc func update(_ clock: Timer) {
    guard clock === timer, state == .running else { return }
    tick += 1
    item.button?.title = "🔴 Stop \(tick)s"
    if tick >= 60 { stop() }
  }
  func stop() {
    guard state == .running, let s = stream else { return }
    state = .stopping
    timer?.invalidate()
    item.button?.title = "Saving…"
    s.stopCapture { e in if let e = e { self.stream(s, didStopWithError: e) } }
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    DispatchQueue.main.async {
      if self.stream === stream && self.state != .saving { self.fail(error) }
    }
  }
  func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
    DispatchQueue.main.async {
      if self.output === recordingOutput {
        self.stream?.stopCapture(completionHandler: nil)
        self.fail(error)
      }
    }
  }
  func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
    DispatchQueue.main.async {
      guard self.output === recordingOutput, let url = self.raw, self.state != .saving else {
        return
      }
      self.timer?.invalidate()
      self.state = .saving
      self.item.button?.title = "Compressing…"
      let target = self.limit
      DispatchQueue.global(qos: .userInitiated).async {
        let result = Result { try compress(url, target) }
        DispatchQueue.main.async {
          switch result {
          case .success(let final):
            try? fm.removeItem(at: url)
            self.reset()
            NSWorkspace.shared.activateFileViewerSelecting([final])
          case .failure(let e): self.fail(e)
          }
        }
      }
    }
  }
}
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--test" {
  let (r, w, h) = try crop(
    CGRect(x: -900, y: 100, width: 701, height: 350),
    on: CGRect(x: -1200, y: -50, width: 1200, height: 900), scale: 2)
  precondition(r.origin == CGPoint(x: 300, y: 400) && w == 1402 && h == 700)
  let src = URL(fileURLWithPath: CommandLine.arguments[2])
  for limit in [9_000_000, 5_000_000, 0] {
    let dst = try compress(src, limit)
    print(dst.path, (try fm.attributesOfItem(atPath: dst.path))[.size]!)
    try fm.moveItem(at: dst, to: dst.appendingPathExtension(String(limit)))
  }
} else {
  let app = NSApplication.shared
  let delegate = Cliplet()
  app.setActivationPolicy(.regular)
  app.delegate = delegate
  app.run()
}
