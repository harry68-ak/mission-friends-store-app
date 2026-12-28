import CallKit
import Flutter
import Intents
import PushKit
import QuickLook
import UIKit
import UserNotifications
import WebKit
import flutter_callkit_incoming

/// 미션프랜즈 아이폰 앱의 네이티브 부분(docs/APP_PLAN.md 4장).
///
/// - 울림: VoIP 푸시(PushKit)를 받으면 Flutter를 기다리지 않고 바로 CallKit 울림을 띄운다. 애플 규칙상 VoIP 푸시를 받으면
///   반드시 CallKit에 알려야 한다 — 늦게 온 울림(보낸 지 60초 넘음)도 알린 뒤 바로 끝낸다(lib/push/payload.dart ringMaxAge와 같은 값).
///   푸시에는 입장권이 없다 — [받기] 뒤 Flutter가 서버에서 받는다(스파이크 8-2 2번).
/// - 장면(UIScene) 방식을 쓰지 않는다: 잠긴 채 VoIP 푸시로 앱이 뒤에서 켜질 때는 장면이 붙지 않아 플러그인이 등록되지 않을 수 있다
///   (HYPOTHESIS — 스파이크 저장소 cb906f3 AppDelegate 머리말). 스파이크에서 확인된 대로 앱 시작 때 플러그인을 등록한다.
///   UIScene으로 옮기는 것은 Flutter가 필수로 바꿀 때 — 옮기면 잠긴 VoIP 울림을 다시 시험(스파이크 8-2 13번).
/// - 통로: mf/push(일반 알림 토큰·VoIP 토큰·알림 누름), mf/system(바깥 주소 열기·통화 id로 끝내기·화면 켜짐 유지·알림 허용 상태·알림 설정 열기), mf/cookies(WebView 쿠키 저장소).
/// - 🔄대화방 파일(2026-12-27 C): mf/system cacheDir(받을 임시 폴더)·openFile(받은 파일을 휴대폰 기본 미리보기 QuickLook으로 — 공유 버튼으로 다른 앱에서도 열 수 있음).
///   파일 고르기는 WKWebView가 <input type=file>의 형식 목록으로 기본 파일 고르기를 스스로 연다(앱 코드 없음).
/// 토큰·쿠키·입장권 값은 기록에 남기지 않는다.
@main
@objc class AppDelegate: FlutterAppDelegate, PKPushRegistryDelegate {
  private var pushChannel: FlutterMethodChannel?
  private var apnsToken: String?
  private var voipToken: String?
  private var dartReady = false
  private var launchNotification: [String: Any]?
  private let callController = CXCallController()
  /// 미리보기가 떠 있는 동안 보여 줄 파일(QLPreviewController의 dataSource는 약한 참조라 여기서 붙잡는다)
  private let filePreview = FilePreviewSource()

  /// 플러그인이 없을 때(위 HYPOTHESIS가 틀렸을 때)도 CallKit에 알리기 위한 예비 공급자 — 알리지 않으면 시스템이 앱을 끝낸다.
  private lazy var fallbackProvider: CXProvider = {
    let config = CXProviderConfiguration()
    config.includesCallsInRecents = false
    return CXProvider(configuration: config)
  }()

  /// 보낸 지 이만큼 지난 울림은 알리고 바로 끝낸다(lib/push/payload.dart ringMaxAge와 같게 — 바꾸면 둘 다).
  private static let ringMaxAgeSec: TimeInterval = 60
  private static let ringDurationMs = 30000

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let messenger = registrar(forPlugin: "MfNative")?.messenger() {
      setUpChannels(messenger)
    }
    UNUserNotificationCenter.current().delegate = self
    application.registerForRemoteNotifications()
    let registry = PKPushRegistry(queue: DispatchQueue.main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // MARK: 통로

  private func setUpChannels(_ messenger: FlutterBinaryMessenger) {
    let push = FlutterMethodChannel(name: "mf/push", binaryMessenger: messenger)
    pushChannel = push
    push.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "tokens":
        var m: [String: String] = [:]
        if let t = self.apnsToken { m["apns"] = t }
        if let t = self.voipToken { m["voip"] = t }
        result(m)
      case "requestAuthorization":
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
          DispatchQueue.main.async { result(nil) }
        }
      case "launchNotification":
        self.dartReady = true
        let n = self.launchNotification
        self.launchNotification = nil
        result(n)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    FlutterMethodChannel(name: "mf/system", binaryMessenger: messenger).setMethodCallHandler { [weak self] call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "openExternal":
        if let s = args?["url"] as? String, let url = URL(string: s), url.scheme == "https" || url.scheme == "http" {
          UIApplication.shared.open(url)
        }
        result(nil)
      case "endCallById":
        // 패키지 endCall(id)는 VoIP 푸시 뒤 넘긴 id 대신 마지막 푸시 통화를 끝낸다(스파이크 8-2 24번, 패키지 3.1.6 원본 확인) —
        // CallKit에 그 id로 직접 끝내기를 요청한다. 그 통화를 가진 공급자(패키지)가 처리한다.
        guard let s = args?["id"] as? String, let uuid = UUID(uuidString: s) else { return result(nil) }
        self?.callController.request(CXTransaction(action: CXEndCallAction(call: uuid))) { _ in
          DispatchQueue.main.async { result(nil) }
        }
      case "releaseWakeLock":
        result(nil)
      case "keepScreenOn":
        // 통화 화면에 있는 동안 화면이 저절로 꺼지지 않게(2026-12-26 2-1)
        UIApplication.shared.isIdleTimerDisabled = (args?["on"] as? Bool) == true
        result(nil)
      case "notificationsEnabled":
        // 앱 메뉴 알림 칸(3-2) — 휴대폰이 이 앱의 알림을 허용했는가
        UNUserNotificationCenter.current().getNotificationSettings { s in
          let ok = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional || s.authorizationStatus == .ephemeral
          DispatchQueue.main.async { result(ok) }
        }
      case "cacheDir":
        result(NSTemporaryDirectory())
      case "openFile":
        result(self?.openFile(path: args?["path"] as? String ?? "") ?? false)
      case "openNotificationSettings":
        // 이 앱의 알림 설정(iOS 16+) — 그 전 판은 이 앱 설정 화면
        var s = UIApplication.openSettingsURLString
        if #available(iOS 16.0, *) { s = UIApplication.openNotificationSettingsURLString }
        if let url = URL(string: s) { UIApplication.shared.open(url) }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    FlutterMethodChannel(name: "mf/cookies", binaryMessenger: messenger).setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      let store = WKWebsiteDataStore.default().httpCookieStore
      switch call.method {
      case "get":
        guard let s = args?["url"] as? String, let url = URL(string: s) else { return result("") }
        store.getAllCookies { cookies in
          let header = cookies.filter { CookieMatch.matches($0, url) }.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
          result(header)
        }
      case "set":
        guard let s = args?["url"] as? String, let url = URL(string: s) else { return result(nil) }
        let lines = (args?["cookies"] as? [String]) ?? []
        let cookies = lines.flatMap { HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": $0], for: url) }
        let group = DispatchGroup()
        for c in cookies {
          group.enter()
          store.setCookie(c) { group.leave() }
        }
        group.notify(queue: .main) { result(nil) }
      case "flush":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: 일반 알림(메시지·수업 알림)

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Foundation.Data) {
    apnsToken = deviceToken.map { String(format: "%02x", $0) }.joined()
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  /// 앱이 앞에 있을 때 온 알림도 위쪽 띠로 보인다.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  /// 알림을 누름 → Flutter에 그 데이터({v, type:"open", path})를 넘긴다(S11). Flutter가 아직 안 떴으면 보관했다가 첫 요청 때.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    var data: [String: Any] = [:]
    for (k, v) in response.notification.request.content.userInfo {
      if let key = k as? String, key != "aps" { data[key] = v }
    }
    if dartReady, let ch = pushChannel {
      ch.invokeMethod("opened", arguments: data)
    } else {
      launchNotification = data
    }
    completionHandler()
  }

  // MARK: VoIP 울림

  func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {
    let token = credentials.token.map { String(format: "%02x", $0) }.joined()
    voipToken = token
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(token)
  }

  func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
    voipToken = nil
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP("")
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didReceiveIncomingPushWith payload: PKPushPayload,
    for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    guard type == .voIP else {
      completion()
      return
    }
    // 서버 → 앱 울림 모양(docs/WEB_APP_BRIDGE.md 4장): { v, type:"ring", classSessionId, ringId, callerName, startsAt, closesAt, sentAt }
    let p = payload.dictionaryPayload
    let ringId = (p["ringId"] as? String).flatMap { UUID(uuidString: $0) } ?? UUID()
    let id = ringId.uuidString.lowercased()
    let name = String(((p["callerName"] as? String) ?? "미션프랜즈").prefix(12))
    var extra: [String: Any] = [:]
    for key in ["classSessionId", "callerName", "startsAt", "closesAt", "sentAt"] {
      if let v = p[key] as? String { extra[key] = v }
    }
    // 울림을 받은 기기 시각 — 켜질 때 정리가 방금 온 울림과 오래 남은 통화를 가른다(스파이크 8-4 "울림에 받은 시각 남기기").
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    extra["receivedAt"] = iso.string(from: Date())
    let stale = AppDelegate.isStale(p["sentAt"] as? String) || (p["type"] as? String) != "ring"

    guard let plugin = SwiftFlutterCallkitIncomingPlugin.sharedInstance else {
      // 예비: 플러그인이 없으면 최소한 CallKit에 알리고 바로 끝낸다(받아도 들어갈 길이 없으므로).
      let update = CXCallUpdate()
      update.remoteHandle = CXHandle(type: .generic, value: name)
      fallbackProvider.reportNewIncomingCall(with: ringId, update: update) { [weak self] _ in
        self?.fallbackProvider.reportCall(with: ringId, endedAt: Date(), reason: .failed)
        completion()
      }
      return
    }
    let data = flutter_callkit_incoming.Data(id: id, nameCaller: name, handle: "수업에 불러요", type: 0)
    data.appName = "미션프랜즈"
    data.duration = AppDelegate.ringDurationMs
    data.extra = extra as NSDictionary
    // 상대 번호 자리에 통화 정보를 묶어 넣지 않음(normalHandle 1), 아이콘 없음, 최근 통화 목록에 남기지 않음(스파이크 8-2 18번).
    data.normalHandle = 1
    data.iconName = ""
    data.includesCallsInRecents = false
    // 소리 모드 videoChat: 울림을 받아 들어가면 아이폰 소리가 스피커로(패키지 기본 모드는 수화기) — 이어폰이 있으면 이어폰(2026-12-28)
    data.audioSessionMode = "videoChat"
    plugin.showCallkitIncoming(data, fromPushKit: true) { [weak self] in
      if stale {
        // 늦게 온 울림·모양이 틀린 푸시: 알린 뒤 바로 끝낸다(애플 규칙은 지키고, 지난 수업에 울리지 않게).
        self?.callController.request(CXTransaction(action: CXEndCallAction(call: ringId))) { _ in }
      }
      completion()
    }
  }

  static func isStale(_ sentAt: String?) -> Bool {
    guard let s = sentAt else { return true }
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let plain = ISO8601DateFormatter()
    guard let t = iso.date(from: s) ?? plain.date(from: s) else { return true }
    let age = Date().timeIntervalSince(t)
    return age > ringMaxAgeSec || age < -30
  }

  // MARK: 다시 걸기 요청 무시

  // 애플 "통화 실패 — [다시 걸기]"나 최근 통화 목록에서 걸면 "통화 걸기" 요청과 함께 앱이 열린다. 우리 앱은 학생이 거는 통화가 없으므로
  // 아무것도 하지 않는다 — 패키지의 걸기 처리는 마지막 통화 정보를 강제로 꺼내 써서(self.data!) 앱이 죽을 수 있다(스파이크 8-2 22번).
  override func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
  ) -> Bool {
    let intent = userActivity.interaction?.intent
    let type = userActivity.activityType
    if intent is INStartCallIntent || type.contains("StartCall") || type.contains("StartAudioCall") || type.contains("StartVideoCall") {
      return true
    }
    return super.application(application, continue: userActivity, restorationHandler: restorationHandler)
  }

  // MARK: 대화방 파일

  /// 앱 임시 폴더의 mf_files 아래 파일만 연다(Flutter coordinator가 받은 곳). 미리보기를 띄우면 true.
  private func openFile(path: String) -> Bool {
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mf_files").standardizedFileURL.path
    let url = URL(fileURLWithPath: path).standardizedFileURL
    guard url.path.hasPrefix(root + "/"), FileManager.default.fileExists(atPath: url.path) else { return false }
    guard let top = topViewController() else { return false }
    filePreview.url = url
    let preview = QLPreviewController()
    preview.dataSource = filePreview
    top.present(preview, animated: true)
    return true
  }

  private func topViewController() -> UIViewController? {
    var vc = window?.rootViewController
    while let next = vc?.presentedViewController { vc = next }
    return vc
  }
}

/// 이 주소로 보낼 쿠키인가(도메인·경로·https 전용·만료). WKHTTPCookieStore에는 "주소로 고르기"가 없어 직접 거른다.
enum CookieMatch {
  static func matches(_ c: HTTPCookie, _ url: URL) -> Bool {
    guard let host = url.host?.lowercased() else { return false }
    if let exp = c.expiresDate, exp < Date() { return false }
    if c.isSecure && url.scheme != "https" { return false }
    var domain = c.domain.lowercased()
    if domain.hasPrefix(".") { domain.removeFirst() }
    let domainOk = host == domain || host.hasSuffix("." + domain)
    let path = url.path.isEmpty ? "/" : url.path
    let pathOk = c.path == "/" || path == c.path || path.hasPrefix(c.path.hasSuffix("/") ? c.path : c.path + "/")
    return domainOk && pathOk
  }
}

/// QuickLook 미리보기에 파일 하나를 주는 부품(대화방 파일 — 2026-12-27 C)
final class FilePreviewSource: NSObject, QLPreviewControllerDataSource {
  var url: URL?

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { url == nil ? 0 : 1 }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
    (url ?? URL(fileURLWithPath: "/")) as NSURL
  }
}
