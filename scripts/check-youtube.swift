import AppKit
import WebKit

let scriptPath = "Xcode/WebExtension/Resources/youtube.js"
let video = URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!

let observer = """
(() => {
  const seen = window.__seen = { loads: 0, interrupted: false };
  for (const [name, value] of [["hidden", false], ["visibilityState", "visible"]]) {
    Object.defineProperty(document, name, { get: () => value });
  }
  Object.defineProperty(navigator, "userActivation", { value: { isActive: false, hasBeenActive: false } });
  document.addEventListener("loadstart", (event) => {
    if (event.target.matches?.("video.html5-main-video")) seen.loads += 1;
  }, true);
  const play = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function () {
    const result = play.call(this);
    result?.catch((error) => { if (error.name === "AbortError") seen.interrupted = true; });
    return result;
  };
})();
"""

let allowSound = """
if (!window.__seen || window.__allowed || location.href === "about:blank") return false;
window.__allowed = true;
new Audio().play().catch(() => {});
return true;
"""

let openNext = """
const link = document.querySelector('ytd-watch-next-secondary-results-renderer a[href*="/watch?v="]');
window.__first = document.querySelector("#movie_player")?.getVideoData?.()?.video_id;
link?.click();
return Boolean(link);
"""

let playback = """
const video = document.querySelector("video.html5-main-video");
const id = document.querySelector("#movie_player")?.getVideoData?.()?.video_id;
const problems = [];
if (!video || video.paused || video.currentTime < 1) problems.push("not playing");
if (video?.muted) problems.push("muted");
if (document.querySelector(".ad-showing")) problems.push("showing an ad");
if (checksReload && (window.__seen.interrupted || window.__seen.loads > 1)) problems.push("loaded twice");
if (!checksReload && id === window.__first) problems.push("still on the first video");
return problems.join(", ");
"""

@MainActor func set(_ object: NSObject, _ name: String, _ value: Int) {
    let selector = NSSelectorFromString(name)
    guard object.responds(to: selector) else {
        print("FAIL this macOS version has no \(name)")
        exit(1)
    }
    typealias Setter = @convention(c) (AnyObject, Selector, Int) -> Void
    unsafeBitCast(object.method(for: selector), to: Setter.self)(object, selector, value)
}

@MainActor func check() async throws {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.mediaTypesRequiringUserActionForPlayback = []
    configuration.applicationNameForUserAgent = "Version/27.0 Safari/605.1.15"
    let preferences = configuration.defaultWebpagePreferences!
    set(preferences, "_setAutoplayPolicy:", 1)
    set(preferences, "_setAllowedAutoplayQuirks:", 2)
    configuration.defaultWebpagePreferences = preferences
    for source in [observer, try String(contentsOfFile: scriptPath, encoding: .utf8)] {
        configuration.userContentController.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    }
    let view = WKWebView(frame: .init(x: 0, y: 0, width: 1280, height: 800), configuration: configuration)
    let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view
    set(view, "_setWindowOcclusionDetectionEnabled:", 0)
    set(view, "_setPageMuted:", 1)
    window.orderBack(nil)

    func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await view.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .page)
    }
    var passed = true
    func report(_ step: String, checksReload: Bool) async throws {
        let problems = try await run(playback, ["checksReload": checksReload]) as? String ?? "no answer"
        print(problems.isEmpty ? "PASS \(step)" : "FAIL \(step): \(problems)")
        passed = passed && problems.isEmpty
    }

    view.load(URLRequest(url: video))
    try await Task.sleep(for: .seconds(5))
    _ = try await run("window.__allowed = true")
    view.reload()
    for _ in 0..<60 {
        try await Task.sleep(for: .milliseconds(50))
        if (try? await run(allowSound)) as? Bool == true { break }
    }
    try await Task.sleep(for: .seconds(12))
    try await report("reload", checksReload: true)
    guard try await run(openNext) as? Bool == true else {
        print("FAIL next video: no suggested video found")
        exit(1)
    }
    try await Task.sleep(for: .seconds(12))
    try await report("next video", checksReload: false)
    exit(passed ? 0 : 1)
}

let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "playback check")
NSApplication.shared.setActivationPolicy(.accessory)
Task { @MainActor in
    do { try await check() } catch {
        print("FAIL \(error)")
        exit(1)
    }
}
NSApplication.shared.run()
