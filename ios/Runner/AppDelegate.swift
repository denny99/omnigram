import UIKit
import Contacts
import Flutter
import ImageIO
import Intents
import UserNotifications
import WebKit
import WidgetKit
import webview_flutter_wkwebview

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Messenger: Delegat der Mitteilungen; nimmt Antworten aus Push-Mitteilungen
  /// an (NotificationReply) und gibt alles andere an FlutterAppDelegate weiter.
  private let notificationDelegate = NotificationCenterDelegate()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Messenger: Kategorie und Delegat schon hier, nicht erst mit der Engine:
    // Eine Antwort aus der Mitteilung startet die App im Hintergrund ohne
    // Szene, und Apple verlangt den Delegaten bis zum Ende des Starts.
    NotificationReply.registerCategories()
    setNotificationDelegate()
    forgetOldConversationDonations()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Messenger: Bis Dezember 2026 spendete die Extension eingehende Nachrichten
  /// mit der Raum-ID und ohne groupIdentifier. Seit es eine Unterhaltung je
  /// Person gibt (`person:<Schlüssel>`), stünde eine Person sonst doppelt in
  /// den Vorschlägen beim Teilen. Einmal alles vergessen; neue Nachrichten
  /// spenden wieder.
  private func forgetOldConversationDonations() {
    let key = "conversation_donations_v2"
    let defaults = UserDefaults.standard
    guard !defaults.bool(forKey: key) else { return }
    INInteraction.deleteAll { error in
      if error == nil { defaults.set(true, forKey: key) }
    }
  }

  /// Messenger: Siri schickt Nachrichten (Antwort auf eine vorgelesene
  /// Mitteilung, auch in CarPlay) an die App selbst, ohne Intents-Extension.
  private let siriMessageHandler = SiriMessageHandler()

  // `override` nur, weil FlutterAppDelegate UIApplicationDelegate übernimmt;
  // es implementiert die Methode nicht, daher kein Aufruf von super.
  override func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
    intent is INSendMessageIntent ? siriMessageHandler : nil
  }

  private func setNotificationDelegate() {
    notificationDelegate.fallback = self
    UNUserNotificationCenter.current().delegate = notificationDelegate
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // Messenger: vor allen Plugins, siehe HomeWidgetsPlugin.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HomeWidgets") {
      HomeWidgetsPlugin.register(with: registrar)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WebCookies") {
      registerWebCookiesChannel(registrar: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "Contacts") {
      registerContactsChannel(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ApnsPush") {
      ApnsPushPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppIconMenu") {
      AppIconMenuPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KeyboardSticker") {
      KeyboardStickerBridge.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SeasonIcon") {
      SeasonIconPlugin.register(with: registrar)
    }

    // From https://pub.dev/packages/flutter_local_notifications#-ios-setup
    // Messenger: über NotificationCenterDelegate, der an self weitergibt.
    setNotificationDelegate()
  }
}

/// Saison-Symbol (lib/seasons/season_icon.dart): wechselt das App-Symbol mit
/// der öffentlichen API `setAlternateIconName`. Die Symbole liegen als
/// `AppIcon-<saison>` im Asset-Katalog und stehen in den Build-Einstellungen
/// des Runner-Targets (ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES); Xcode
/// trägt sie damit selbst unter CFBundleAlternateIcons ins Info.plist ein.
/// `setSeasonIcon` mit dem Namen einer Saison oder nil (Standardsymbol).
///
/// iOS zeigt nach jedem Wechsel einen Hinweis. Gewechselt wird deshalb nur,
/// wenn das Ziel vom aktuellen Symbol abweicht und die App aktiv ist. Antwort
/// `true`: das Symbol ist jetzt das gewünschte; `false`: gerade nicht möglich,
/// die App versucht es beim nächsten Wechsel in den Vordergrund wieder.
class SeasonIconPlugin: NSObject, FlutterPlugin {
  private static let seasons: Set<String> = [
    "newyear", "winter", "spring", "easter", "summer", "autumn", "halloween", "christmas",
  ]

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "com.deltastone.chat/app_icon", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(SeasonIconPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "setSeasonIcon" else {
      result(FlutterMethodNotImplemented)
      return
    }
    let season = call.arguments as? String
    if let season, !Self.seasons.contains(season) {
      result(FlutterError(code: "unknown_season", message: season, details: nil))
      return
    }
    let app = UIApplication.shared
    let target = season.map { "AppIcon-\($0)" }
    if app.alternateIconName == target {
      result(true)
      return
    }
    guard app.supportsAlternateIcons, app.applicationState == .active else {
      result(false)
      return
    }
    app.setAlternateIconName(target) { error in
      if let error {
        NSLog("SeasonIcon: %@", error.localizedDescription)
      }
      DispatchQueue.main.async { result(error == nil) }
    }
  }
}

/// Schnellaktionen am App-Symbol (lib/utils/app_icon_menu.dart): „Alles
/// gelesen“ und die drei neuesten ungelesenen Chats. Die App schickt die
/// Liste nach jedem Sync, dazu die festen Texte in ihrer Sprache (`labels`);
/// eine Auswahl geht als `read_all` oder `room:<id>`
/// zurück. Beim Kaltstart kommt sie mit der Szene und wartet, bis die App sie
/// mit takePending abholt.
class AppIconMenuPlugin: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  private static let readAllType = "com.deltastone.chat.read_all"
  private static let roomType = "com.deltastone.chat.room"
  private static let maxRooms = 3
  private var channel: FlutterMethodChannel?
  private var pending: String?
  private var ready = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = AppIconMenuPlugin()
    let channel = FlutterMethodChannel(
      name: "com.deltastone.chat/app_menu", binaryMessenger: registrar.messenger())
    instance.channel = channel
    registrar.addMethodCallDelegate(instance, channel: channel)
    registrar.addSceneDelegate(instance)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "setItems":
      let args = call.arguments as? [String: Any] ?? [:]
      setShortcuts(
        args["rooms"] as? [[String: Any]] ?? [],
        labels: args["labels"] as? [String: String] ?? [:])
      result(nil)
    case "takePending":
      ready = true
      result(pending)
      pending = nil
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func setShortcuts(_ rooms: [[String: Any]], labels: [String: String]) {
    var items: [UIApplicationShortcutItem] = []
    if !rooms.isEmpty {
      items.append(
        UIApplicationShortcutItem(
          type: Self.readAllType, localizedTitle: labels["readAllShort"]
            ?? String(localized: "Mark all read", comment: "App icon quick action"),
          localizedSubtitle: labels["unreadChats"]
            ?? String(
              localized: "\(rooms.count) unread chats", comment: "App icon quick action subtitle"),
          icon: UIApplicationShortcutIcon(systemImageName: "checkmark.circle"), userInfo: nil))
    }
    for room in rooms.prefix(Self.maxRooms) {
      guard let id = room["id"] as? String else { continue }
      let count = room["count"] as? Int ?? 1
      items.append(
        UIApplicationShortcutItem(
          type: Self.roomType, localizedTitle: room["title"] as? String ?? id,
          localizedSubtitle: room["subtitle"] as? String
            ?? String(localized: "\(count) unread", comment: "Unread messages of a chat"),
          icon: UIApplicationShortcutIcon(systemImageName: "bubble.left"),
          userInfo: ["id": id as NSString]))
    }
    DispatchQueue.main.async { UIApplication.shared.shortcutItems = items }
  }

  private func action(for item: UIApplicationShortcutItem) -> String? {
    switch item.type {
    case Self.readAllType: return "read_all"
    case Self.roomType: return (item.userInfo?["id"] as? String).map { "room:\($0)" }
    default: return nil
    }
  }

  private func send(_ action: String) {
    if ready {
      channel?.invokeMethod("action", arguments: action)
    } else {
      pending = action
    }
  }

  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    if let item = connectionOptions?.shortcutItem, let action = action(for: item) {
      send(action)
    }
    return false
  }

  func windowScene(
    _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) -> Bool {
    guard let action = action(for: shortcutItem) else { return false }
    send(action)
    completionHandler(true)
    return true
  }
}

/// Kanal für Push (lib/utils/apns_push.dart): holt den APNs-Gerätetoken, den
/// die App als Pusher bei Synapse anmeldet; Synapse schickt die Pushes an den
/// eigenen Sygnal, der sie an Apple gibt. Ohne Firebase.
///
/// `environment` sagt, ob der Token für die Sandbox oder für Produktion gilt
/// (aus dem Profil im Bundle; ohne Profil, also aus dem App Store oder
/// TestFlight, Produktion). Sygnal braucht dafür je ein Zertifikat.
class ApnsPushPlugin: NSObject, FlutterPlugin {
  private var token: String?
  private var waiting: [FlutterResult] = []

  /// Kanal der laufenden App, für `shouldPresent`.
  private static var channel: FlutterMethodChannel?

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = ApnsPushPlugin()
    let channel = FlutterMethodChannel(
      name: "com.deltastone.chat/apns", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instance, channel: channel)
    registrar.addApplicationDelegate(instance)
    Self.channel = channel
  }

  /// Ob eine Push-Mitteilung im Vordergrund erscheinen soll. Die App sagt
  /// nein für den offenen Chat (`ApnsPush.answerForegroundPushes` in
  /// lib/utils/apns_push.dart). Ohne App oder ohne Antwort binnen 2 s: ja.
  static func shouldPresent(roomId: String, completion: @escaping (Bool) -> Void) {
    DispatchQueue.main.async {
      guard let channel = channel else {
        completion(true)
        return
      }
      var answered = false
      let finish = { (present: Bool) in
        if answered { return }
        answered = true
        completion(present)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish(true) }
      channel.invokeMethod("shouldPresent", arguments: roomId) { result in
        DispatchQueue.main.async { finish((result as? Bool) ?? true) }
      }
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "setSiriPersons":
      // Messenger: Geist → Person für Siri (lib/utils/siri_persons.dart).
      SiriConversations.storePersons(call.arguments as? [String: Any] ?? [:])
      result(nil)
    case "donateConversation":
      // Messenger (Teilen): gesendete Nachricht als Spende für die
      // Vorschläge im Teilen-Fenster und für Siri (lib/utils/share_suggestions.dart).
      let arguments = call.arguments as? [String: Any] ?? [:]
      guard
        let donation = SiriConversations.Donation(
          arguments: arguments, image: (arguments["image"] as? FlutterStandardTypedData)?.data)
      else {
        result(false)
        return
      }
      SiriConversations.record(donation.entry(time: Date().timeIntervalSince1970))
      let interaction = INInteraction(intent: donation.intent, response: nil)
      interaction.direction = .outgoing
      interaction.groupIdentifier = donation.conversation
      interaction.donate { error in
        if let error = error {
          NSLog("[Messenger] Spende für Vorschläge fehlgeschlagen: %@", error.localizedDescription)
        }
        // Messenger (Teilen): letzte Spende in der App Group, zum Nachsehen
        // ohne Geräte-Log (`devicectl device copy from`, Schlüssel
        // share_donation_last).
        UserDefaults(suiteName: SiriConversations.appGroup)?.set(
          [
            "time": Date().timeIntervalSince1970,
            "conversation": donation.conversation,
            "recipients": donation.recipients.count,
            "image": donation.image != nil,
            "error": error?.localizedDescription ?? "",
          ], forKey: "share_donation_last")
        DispatchQueue.main.async { result(error == nil) }
      }
    case "forgetConversations":
      // Messenger (Teilen): Spenden verlassener Chats löschen, damit sie
      // nicht mehr vorgeschlagen werden.
      for conversation in call.arguments as? [String] ?? [] {
        INInteraction.delete(with: conversation) { error in
          if let error = error {
            NSLog("[Messenger] Spenden nicht gelöscht: %@", error.localizedDescription)
          }
        }
      }
      result(nil)
    case "takeSharedConversation":
      // Messenger (Teilen): Unterhaltung aus dem Vorschlag, über den die Share
      // Extension geöffnet wurde; nur einmal.
      result(SiriConversations.takeSharedConversation())
    case "getToken":
      if let token = token {
        result(token)
        return
      }
      waiting.append(result)
      DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
    case "environment":
      result(apnsEnvironment())
    case "openNotificationSettings":
      // Messenger: die Mitteilungs-Seite dieser App in den iOS-Einstellungen;
      // dort steht „Mitteilungen ankündigen“, sobald es global an ist.
      // Unter iOS 16 gibt es den Link nicht, dann die App-Einstellungen.
      let link: String
      if #available(iOS 16.0, *) {
        link = UIApplication.openNotificationSettingsURLString
      } else {
        link = UIApplication.openSettingsURLString
      }
      if let url = URL(string: link) {
        UIApplication.shared.open(url) { result($0) }
      } else {
        result(false)
      }
    case "requestSiri":
      // Messenger: Siri darf Nachrichten vorlesen und Antworten senden. iOS
      // fragt nur, solange noch nicht entschieden ist; danach sofort zurück.
      INPreferences.requestSiriAuthorization { status in
        DispatchQueue.main.async { result(status == .authorized) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
    token = hex
    let results = waiting
    waiting = []
    results.forEach { $0(hex) }
  }

  func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    let results = waiting
    waiting = []
    results.forEach {
      $0(FlutterError(code: "apns", message: error.localizedDescription, details: nil))
    }
  }
}

/// `development` oder `production`: aps-environment aus embedded.mobileprovision.
func apnsEnvironment() -> String {
  guard
    let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
    let data = try? Data(contentsOf: url),
    let text = String(data: data, encoding: .isoLatin1),
    let start = text.range(of: "<?xml"),
    let end = text.range(of: "</plist>"),
    let plist = try? PropertyListSerialization.propertyList(
      from: Data(text[start.lowerBound..<end.upperBound].utf8), format: nil)
      as? [String: Any],
    let entitlements = plist["Entitlements"] as? [String: Any],
    let environment = entitlements["aps-environment"] as? String
  else {
    return "production"
  }
  return environment
}

/// Kanal für den Netz-Login (lib/networks/web_cookies.dart): liest und löscht
/// die Cookies der eingebetteten Webansicht. Googles Anmelde-Cookies sind
/// HttpOnly und per JavaScript nicht erreichbar.
func registerWebCookiesChannel(registrar: FlutterPluginRegistrar) {
  let channel = FlutterMethodChannel(
    name: "com.deltastone.chat/web_cookies", binaryMessenger: registrar.messenger())
  channel.setMethodCallHandler { call, result in
    let store = WKWebsiteDataStore.default()
    switch call.method {
    case "getAll":
      store.httpCookieStore.getAllCookies { cookies in
        result(cookies.map {
          ["name": $0.name, "value": $0.value, "domain": $0.domain, "path": $0.path]
        })
      }
    case "clear":
      store.removeData(
        ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: Date.distantPast
      ) { result(nil) }
    case "hidePasskeys":
      guard let id = call.arguments as? Int,
        let webView = FWFWebViewFlutterWKWebViewExternalAPI.webView(
          forIdentifier: Int64(id), withPluginRegistrar: registrar)
      else {
        result(FlutterError(code: "web_cookies", message: "web view not found", details: nil))
        return
      }
      webView.configuration.userContentController.addUserScript(hidePasskeysScript)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// Läuft in der Google-Anmeldung vor jedem Seitenaufruf (WebCookies.hidePasskeys).
/// Ohne WebAuthn bietet Google das Passwort an, statt auf einen Passkey zu
/// warten, den Apple einer eingebetteten Webansicht nicht gibt.
let hidePasskeysScript = WKUserScript(
  source: """
    delete window.PublicKeyCredential;
    if (navigator.credentials) {
      const unavailable = () => Promise.reject(new DOMException('', 'NotAllowedError'));
      navigator.credentials.get = unavailable;
      navigator.credentials.create = unavailable;
    }
    """,
  injectionTime: .atDocumentStart, forMainFrameOnly: false)

/// Kanal für die Homescreen-Widgets (lib/home_widgets/home_widgets.dart,
/// docs/HOME_WIDGETS.md): Die App schreibt in den Ordner in der App Group, die
/// Widgets („Omnigram Widgets“) lesen daraus.
///
/// Dazu die Adresse, mit der ein Widget die beendete App startet. In der
/// laufenden App reicht Flutter sie selbst an den Router, beim Start nicht:
/// receive_sharing_intent meldet jeden Startlink als erledigt, auch fremde.
/// Deshalb vor den Plugins angemeldet; die App holt sie mit takePending ab.
///
/// Steuerelemente im Control Center gehen denselben Weg über `open`.
class HomeWidgetsPlugin: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  // Statisch: Ein Steuerelement kann die App starten, bevor es die Engine und
  // damit dieses Plugin gibt.
  private static var channel: FlutterMethodChannel?
  private static var pending: String?
  /// Dart hört erst ab dem ersten takePending zu.
  private static var isListening = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = HomeWidgetsPlugin()
    let channel = FlutterMethodChannel(
      name: "com.deltastone.chat/home_widgets", binaryMessenger: registrar.messenger())
    self.channel = channel
    isListening = false
    registrar.addMethodCallDelegate(instance, channel: channel)
    registrar.addSceneDelegate(instance)
    if #available(iOS 18.5, *) {
      NotificationCenter.default.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { _ in TableActivities.sync() }
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "directory":
      do {
        result(try homeWidgetsDirectory()?.path)
      } catch {
        result(
          FlutterError(code: "home_widgets", message: error.localizedDescription, details: nil))
      }
    case "reload":
      WidgetCenter.shared.reloadAllTimelines()
      if #available(iOS 18.5, *) {
        // Sonst bliebe der Name nach dem Abmelden stehen.
        ControlCenter.shared.reloadControls(ofKind: HomeWidgetControlKind.person)
        TableActivities.sync()
      }
      result(nil)
    case "takePending":
      Self.isListening = true
      result(Self.pending)
      Self.pending = nil
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    if let url = connectionOptions?.urlContexts.first?.url, Self.isLink(url) {
      Self.pending = url.absoluteString
    }
    return false
  }

  /// Schema und Host wie HomeWidgetLink (lib/home_widgets/home_widget_link.dart).
  static func isLink(_ url: URL) -> Bool {
    url.scheme == "com.deltastone.chat-dev" && url.host == "widget"
  }

  /// Auf dem Hauptthread aufrufen. Entweder jetzt oder über takePending, nie
  /// beides.
  static func open(_ url: URL) {
    if isListening, let channel {
      channel.invokeMethod("open", arguments: url.absoluteString)
    } else {
      pending = url.absoluteString
    }
  }
}

/// Was `HomeWidgetOpenIntent` (Steuerelemente im Control Center) in der App
/// öffnet. Der Intent holt sie vorher nach vorn.
@available(iOS 18.5, *)
@MainActor
enum HomeWidgetOpener {
  static func open(_ url: URL) async {
    if HomeWidgetsPlugin.isLink(url) {
      HomeWidgetsPlugin.open(url)
    } else if url == HomeWidgetLink.claude {
      await openClaude()
    }
  }

  /// Wie openClaudeApp (lib/networks/app_shortcuts.dart): claude://, ohne die App
  /// claude.ai. Nicht über Dart: So muss niemand auf den Start warten.
  private static func openClaude() async {
    // Eine App, die noch nicht vorn ist, darf keine andere öffnen.
    for _ in 0..<50 where UIApplication.shared.applicationState != .active {
      try? await Task.sleep(for: .milliseconds(100))
    }
    if await UIApplication.shared.open(HomeWidgetLink.claude) { return }
    if let web = URL(string: "https://claude.ai/") { _ = await UIApplication.shared.open(web) }
  }
}

/// `<App Group>/widgets`; nil, wenn die App Group fehlt. Der Dateischutz gilt
/// auch für alles, was darin entsteht: Widgets lesen auch bei gesperrtem Gerät.
private func homeWidgetsDirectory() throws -> URL? {
  let files = FileManager.default
  guard
    let container = files.containerURL(
      forSecurityApplicationGroupIdentifier: SiriConversations.appGroup)
  else { return nil }
  let directory = container.appendingPathComponent("widgets", isDirectory: true)
  try files.createDirectory(at: directory, withIntermediateDirectories: true)
  // Nicht beim Anlegen: Für einen Ordner, den es schon gibt, zählte es nicht.
  try files.setAttributes(
    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
    ofItemAtPath: directory.path)
  return directory
}

/// Kanal für die Kontakte (lib/contacts/contact_book.dart): liest das
/// Adressbuch, damit die App die Chats aus allen Netzen den Personen zuordnen
/// und Anrufe und SMS starten kann, und ergänzt Kontakte um die Chats. Gefragt
/// wird erst, wenn die Seite Kontakte aufgeht, nie beim Start.
///
/// Schreiben nur hinzufügend: addToContact und createContact legen Nummern,
/// Profile und Links an, die noch fehlen, und löschen oder überschreiben nie.
func registerContactsChannel(messenger: FlutterBinaryMessenger) {
  let channel = FlutterMethodChannel(
    name: "com.deltastone.chat/contacts", binaryMessenger: messenger)
  let store = CNContactStore()
  // Ändert sich das Adressbuch (Kontakte-App, iCloud, diese App selbst),
  // liest Dart es neu; vorher sah man einen neuen Namen erst nach einem
  // Neustart. iOS stellt die Meldung beim Zurückkehren in die App zu.
  NotificationCenter.default.addObserver(
    forName: .CNContactStoreDidChange, object: nil, queue: .main
  ) { _ in
    channel.invokeMethod("changed", arguments: nil)
  }
  channel.setMethodCallHandler { call, result in
    switch call.method {
    case "status":
      result(contactsAuthorizationStatus())
    case "requestAccess":
      store.requestAccess(for: .contacts) { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }
    case "getAll":
      replyInBackground(result) { try fetchAllContacts(store: store) }
    case "addToContact":
      let args = call.arguments as? [String: Any] ?? [:]
      replyInBackground(result) {
        try addToContact(
          store: store, id: args["id"] as? String ?? "",
          payload: args["payload"] as? [String: Any] ?? [:])
      }
    case "createContact":
      let payload = call.arguments as? [String: Any] ?? [:]
      replyInBackground(result) { try createContact(store: store, payload: payload) }
    case "defaultContainer":
      replyInBackground(result) { try defaultContainer(store: store) }
    case "containers":
      replyInBackground(result) { try listContainers(store: store) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// Arbeitet im Hintergrund (das Adressbuch kann groß sein) und antwortet auf
/// dem Hauptthread; Fehler gehen als FlutterError "contacts" zurück.
private func replyInBackground(
  _ result: @escaping FlutterResult, _ work: @escaping () throws -> Any?
) {
  DispatchQueue.global(qos: .userInitiated).async {
    do {
      let value = try work()
      DispatchQueue.main.async { result(value) }
    } catch {
      DispatchQueue.main.async {
        result(FlutterError(code: "contacts", message: error.localizedDescription, details: nil))
      }
    }
  }
}

private func contactsAuthorizationStatus() -> String {
  let status = CNContactStore.authorizationStatus(for: .contacts)
  switch status {
  case .authorized: return "authorized"
  case .notDetermined: return "notDetermined"
  case .denied, .restricted: return "denied"
  default:
    // .limited (rawValue 4) gibt es erst ab iOS 18, das Deployment-Ziel ist älter.
    return status.rawValue == 4 ? "limited" : "denied"
  }
}

private func containerTypeName(_ type: CNContainerType) -> String {
  switch type {
  case .local: return "local"
  case .exchange: return "exchange"
  case .cardDAV: return "cardDAV"
  default: return "unassigned"
  }
}

/// Konto je Kontakt, damit die App vor dem Schreiben sagen kann, wohin es
/// geht (iCloud, Google …). Ein Abruf je Konto statt einer Abfrage je Kontakt.
private func containersByContact(store: CNContactStore) -> [String: CNContainer] {
  var map: [String: CNContainer] = [:]
  let containers = (try? store.containers(matching: nil)) ?? []
  for container in containers {
    let predicate = CNContact.predicateForContactsInContainer(
      withIdentifier: container.identifier)
    let contacts =
      (try? store.unifiedContacts(
        matching: predicate, keysToFetch: [CNContactIdentifierKey as CNKeyDescriptor])) ?? []
    for contact in contacts where map[contact.identifier] == nil {
      map[contact.identifier] = container
    }
  }
  return map
}

private func fetchAllContacts(store: CNContactStore) throws -> [[String: Any]] {
  let keys: [CNKeyDescriptor] = [
    CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
    CNContactIdentifierKey as CNKeyDescriptor,
    CNContactOrganizationNameKey as CNKeyDescriptor,
    CNContactPhoneNumbersKey as CNKeyDescriptor,
    CNContactEmailAddressesKey as CNKeyDescriptor,
    CNContactSocialProfilesKey as CNKeyDescriptor,
    CNContactUrlAddressesKey as CNKeyDescriptor,
    CNContactThumbnailImageDataKey as CNKeyDescriptor,
    CNContactBirthdayKey as CNKeyDescriptor,
  ]
  let containers = containersByContact(store: store)
  let request = CNContactFetchRequest(keysToFetch: keys)
  request.sortOrder = .userDefault
  var list: [[String: Any]] = []
  try store.enumerateContacts(with: request) { contact, _ in
    let fullName = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
    let phones: [[String: String]] = contact.phoneNumbers.map { phone in
      [
        "label": phone.label.map { CNLabeledValue<CNPhoneNumber>.localizedString(forLabel: $0) }
          ?? "",
        "value": phone.value.stringValue,
      ]
    }
    let profiles: [[String: String]] = contact.socialProfiles.map { profile in
      [
        "service": profile.value.service,
        "username": profile.value.username,
        "url": profile.value.urlString,
      ]
    }
    let urls: [[String: String]] = contact.urlAddresses.map { url in
      [
        "label": url.label.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) } ?? "",
        "value": url.value as String,
      ]
    }
    let container = containers[contact.identifier]
    var map: [String: Any] = [
      "id": contact.identifier,
      "displayName": fullName.isEmpty ? contact.organizationName : fullName,
      "phones": phones,
      "emails": contact.emailAddresses.map { $0.value as String },
      "socialProfiles": profiles,
      "urls": urls,
      "containerName": container?.name ?? "",
      "containerType": container.map { containerTypeName($0.type) } ?? "",
    ]
    if let data = contact.thumbnailImageData {
      map["thumbnail"] = FlutterStandardTypedData(bytes: data)
    }
    // Messenger (Geburtstag): Monat und Tag, das Jahr nur, wenn es eingetragen ist.
    if let birthday = contact.birthday, let month = birthday.month, let day = birthday.day {
      var date: [String: Int] = ["month": month, "day": day]
      if let year = birthday.year { date["year"] = year }
      map["birthday"] = date
    }
    list.append(map)
  }
  return list
}

/// Gleiche Nummer, wenn die letzten Ziffern übereinstimmen („0157…“ und
/// „+49157…“).
private func samePhone(_ a: String, _ b: String) -> Bool {
  let da = a.filter { $0.isNumber }
  let db = b.filter { $0.isNumber }
  let k = min(da.count, db.count, 9)
  return k >= 6 && da.suffix(k) == db.suffix(k)
}

/// Hängt an, was noch fehlt; liefert die Zahl der neuen Felder.
private func applyContactPayload(_ contact: CNMutableContact, _ payload: [String: Any]) -> Int {
  var added = 0
  for phone in payload["phones"] as? [String] ?? []
  where !contact.phoneNumbers.contains(where: { samePhone($0.value.stringValue, phone) }) {
    contact.phoneNumbers.append(
      CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: phone)))
    added += 1
  }
  for email in payload["emails"] as? [String] ?? []
  where !contact.emailAddresses.contains(where: {
    ($0.value as String).lowercased() == email.lowercased()
  }) {
    contact.emailAddresses.append(CNLabeledValue(label: CNLabelHome, value: email as NSString))
    added += 1
  }
  for profile in payload["socialProfiles"] as? [[String: String]] ?? [] {
    let service = profile["service"] ?? ""
    let username = profile["username"] ?? ""
    let url = profile["url"] ?? ""
    let present = contact.socialProfiles.contains(where: {
      $0.value.service.lowercased() == service.lowercased()
        && ((!url.isEmpty && $0.value.urlString == url)
          || $0.value.username.lowercased() == username.lowercased())
    })
    if service.isEmpty || present { continue }
    contact.socialProfiles.append(
      CNLabeledValue(
        label: nil,
        value: CNSocialProfile(
          urlString: url.isEmpty ? nil : url, username: username, userIdentifier: nil,
          service: service)))
    added += 1
  }
  for link in payload["urls"] as? [[String: String]] ?? [] {
    let value = link["value"] ?? ""
    if value.isEmpty || contact.urlAddresses.contains(where: { ($0.value as String) == value }) {
      continue
    }
    contact.urlAddresses.append(CNLabeledValue(label: link["label"], value: value as NSString))
    added += 1
  }
  return added
}

private func addToContact(store: CNContactStore, id: String, payload: [String: Any]) throws
  -> Int
{
  let keys: [CNKeyDescriptor] = [
    CNContactPhoneNumbersKey as CNKeyDescriptor,
    CNContactEmailAddressesKey as CNKeyDescriptor,
    CNContactSocialProfilesKey as CNKeyDescriptor,
    CNContactUrlAddressesKey as CNKeyDescriptor,
  ]
  let contact = try store.unifiedContact(withIdentifier: id, keysToFetch: keys)
  guard let mutable = contact.mutableCopy() as? CNMutableContact else { return 0 }
  let added = applyContactPayload(mutable, payload)
  if added > 0 {
    let request = CNSaveRequest()
    request.update(mutable)
    try store.execute(request)
  }
  return added
}

private func createContact(store: CNContactStore, payload: [String: Any]) throws -> String {
  let contact = CNMutableContact()
  contact.givenName = payload["givenName"] as? String ?? ""
  contact.familyName = payload["familyName"] as? String ?? ""
  _ = applyContactPayload(contact, payload)
  let request = CNSaveRequest()
  let containerId = (payload["containerId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
  request.add(contact, toContainerWithIdentifier: containerId)
  try store.execute(request)
  return contact.identifier
}

/// Alle Konten des Adressbuchs (iCloud, Google, Exchange, „Auf meinem Mac“),
/// damit die App fragen kann, wohin ein neuer Kontakt kommt.
private func listContainers(store: CNContactStore) throws -> [[String: Any]] {
  let defaultId = store.defaultContainerIdentifier()
  return try store.containers(matching: nil).map { container in
    [
      "id": container.identifier,
      "name": container.name,
      "type": containerTypeName(container.type),
      "isDefault": container.identifier == defaultId,
    ]
  }
}

private func defaultContainer(store: CNContactStore) throws -> [String: String] {
  let id = store.defaultContainerIdentifier()
  let containers = try store.containers(
    matching: CNContainer.predicateForContainers(withIdentifiers: [id]))
  guard let container = containers.first else { return ["name": "", "type": ""] }
  return ["name": container.name, "type": containerTypeName(container.type)]
}

/// Delegat der Mitteilungszentrale: Antworten und „Als gelesen markieren“
/// aus Push-Mitteilungen gehen an NotificationReply, alles andere (Tipps,
/// eigene Mitteilungen der App) wie bisher an FlutterAppDelegate und damit an
/// flutter_local_notifications. Das Plugin übergeht Push-Mitteilungen, die es
/// nicht selbst gezeigt hat.
final class NotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {
  weak var fallback: UNUserNotificationCenterDelegate?

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    // Messenger: Push-Mitteilungen im Vordergrund. Die Extension setzt für
    // flutter_local_notifications `presentAlert` & Co. auf false, weil upstream
    // die App sie dann über Firebase selbst zeigt; ohne Firebase erschien im
    // Vordergrund gar nichts. Die App sagt, ob der Raum gerade offen ist.
    let request = notification.request
    if request.trigger is UNPushNotificationTrigger,
      let roomId = request.content.userInfo["room_id"] as? String
    {
      ApnsPushPlugin.shouldPresent(roomId: roomId) { present in
        completionHandler(present ? [.banner, .list, .sound] : [])
      }
      return
    }
    if fallback?.userNotificationCenter?(
      center, willPresent: notification, withCompletionHandler: completionHandler) == nil
    {
      completionHandler([])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if NotificationReply.shared.handle(response, completionHandler: completionHandler) { return }
    if fallback?.userNotificationCenter?(
      center, didReceive: response, withCompletionHandler: completionHandler) == nil
    {
      completionHandler()
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?
  ) {
    fallback?.userNotificationCenter?(center, openSettingsFor: notification)
  }
}

/// Antworten aus der Mitteilung (lib/utils/notification_reply.dart). Die
/// Notification Service Extension gibt jeder Push-Mitteilung einer Nachricht
/// die Kategorie `message`; deren Aktionen landen hier. Für sie startet eine
/// Flutter-Engine ohne Oberfläche mit `notificationReplyMain`, die die
/// Aktionen über den Kanal `com.deltastone.chat/notification_reply` abholt:
/// `next` liefert die nächste (oder nil), `finished` beendet die Engine, wenn
/// keine mehr wartet. Läuft die App, schickt die Engine die Aktion an deren
/// Clients weiter. Höchstens 28 s, so lange hält eine Hintergrund-Aufgabe die
/// App wach.
///
/// Kategorie und Aktions-IDs gleich wie in Dart (`messageNotificationCategoryId`,
/// `FluffyChatNotificationActions`) und in NotificationService.swift.
final class NotificationReply {
  static let shared = NotificationReply()

  static let categoryId = "message"
  static let replyAction = "reply"
  static let markAsReadAction = "markAsRead"
  static let muteAction = "mute"

  private static let channelName = "com.deltastone.chat/notification_reply"
  private static let timeoutSeconds = 28.0

  private var queue: [[String: Any]] = []
  private var completions: [() -> Void] = []
  private var engine: FlutterEngine?
  private var channel: FlutterMethodChannel?
  private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
  private var timeout: DispatchWorkItem?

  /// Ersetzt die Kategorien der App; flutter_local_notifications setzt am
  /// iPhone keine eigenen (nur wenn welche übergeben werden).
  static func registerCategories() {
    let reply = UNTextInputNotificationAction(
      identifier: replyAction,
      title: String(localized: "Reply", comment: "Notification action"),
      // Vom Sperrbildschirm nur nach Face ID.
      options: [.authenticationRequired],
      textInputButtonTitle: String(localized: "Send", comment: "Notification reply button"),
      textInputPlaceholder: String(
        localized: "Write a message…", comment: "Notification reply placeholder"))
    let markAsRead = UNNotificationAction(
      identifier: markAsReadAction,
      title: String(localized: "Mark as read", comment: "Notification action"), options: [])
    // Wie upstream (`messageNotificationCategory` in Dart): „Stumm“ stellt den
    // Raum auf „Nur Erwähnungen“; bei verborgener Vorschau zeigt der
    // Sperrbildschirm wenigstens den Chatnamen.
    let mute = UNNotificationAction(
      identifier: muteAction, title: String(localized: "Mute", comment: "Notification action"),
      options: [])
    let category = UNNotificationCategory(
      // Messenger: INSendMessageIntent, damit Siri auf vorgelesene
      // Mitteilungen antworten kann (SiriMessageHandler).
      identifier: categoryId, actions: [reply, markAsRead, mute],
      intentIdentifiers: [INSendMessageIntentIdentifier],
      options: [.hiddenPreviewsShowTitle])
    UNUserNotificationCenter.current().setNotificationCategories([category])
  }

  /// Übernimmt die Aktion, wenn sie zu einer Push-Mitteilung gehört; sonst
  /// false (dann geht sie an flutter_local_notifications).
  func handle(_ response: UNNotificationResponse, completionHandler: @escaping () -> Void) -> Bool {
    let actionId = response.actionIdentifier
    guard [Self.replyAction, Self.markAsReadAction, Self.muteAction].contains(actionId) else {
      return false
    }
    let info = response.notification.request.content.userInfo
    // Push-Mitteilungen tragen `room_id` und `event_id` vom Pusher; eigene
    // Mitteilungen der App nur `payload`, die gehören dem Plugin. Die
    // Extension setzt seit upstream auch `payload` (Tippen öffnet den Chat),
    // der Client-Name steht dort vorne.
    guard let roomId = info["room_id"] as? String,
      let eventId = info["event_id"] as? String,
      let clientName = info["client_name"] as? String
        ?? (info["payload"] as? String)?.split(separator: "|").first.map(String.init)
    else { return false }
    var action: [String: Any] = [
      "action": actionId,
      "payload": "\(clientName)|\(roomId)|\(eventId)",
    ]
    if actionId == Self.replyAction {
      let text = (response as? UNTextInputNotificationResponse)?.userText ?? ""
      if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        completionHandler()
        return true
      }
      action["input"] = text
    }
    queue.append(action)
    completions.append(completionHandler)
    startIfNeeded()
    removeDelivered(thread: "\(clientName)_\(roomId)")
    return true
  }

  /// Messenger: Nachricht von Siri (SiriMessageHandler) in dieselbe
  /// Warteschlange wie „Antworten“ aus der Mitteilung; `notificationReplyMain`
  /// schickt sie mit den Clients der App. Nur auf dem Hauptthread aufrufen.
  /// `thread` nil: an eine Person, deren Raum erst Dart wählt.
  func enqueueSiriReply(payload: String, text: String, thread: String?) {
    queue.append(["action": Self.replyAction, "payload": payload, "input": text])
    startIfNeeded()
    if let thread = thread { removeDelivered(thread: thread) }
  }

  /// Die übrigen Mitteilungen des Raums weg (gleiche threadIdentifier wie in
  /// NotificationService.swift); der Raum gilt danach als gelesen.
  private func removeDelivered(thread: String) {
    let center = UNUserNotificationCenter.current()
    center.getDeliveredNotifications { notifications in
      let ids = notifications
        .filter { $0.request.content.threadIdentifier == thread }
        .map { $0.request.identifier }
      if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }
  }

  private func startIfNeeded() {
    if engine != nil { return }
    backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "NotificationReply") {
      [weak self] in self?.finish()
    }
    let engine = FlutterEngine(name: "NotificationReply", project: nil, allowHeadlessExecution: true)
    engine.run(
      withEntrypoint: "notificationReplyMain",
      libraryURI: "package:fluffychat/utils/notification_reply.dart")
    GeneratedPluginRegistrant.register(with: engine)
    let channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "next":
        result(self.queue.isEmpty ? nil : self.queue.removeFirst())
      case "finished":
        if self.queue.isEmpty {
          result(false)
          self.finish()
        } else {
          result(true)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.engine = engine
    self.channel = channel
    let timeout = DispatchWorkItem { [weak self] in self?.finish() }
    self.timeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeoutSeconds, execute: timeout)
  }

  private func finish() {
    timeout?.cancel()
    timeout = nil
    channel?.setMethodCallHandler(nil)
    channel = nil
    let engine = self.engine
    self.engine = nil
    queue.removeAll()
    let completions = self.completions
    self.completions = []
    completions.forEach { $0() }
    // Erst nach der Antwort auf `finished` abbauen.
    DispatchQueue.main.async { engine?.destroyContext() }
    if backgroundTask != .invalid {
      UIApplication.shared.endBackgroundTask(backgroundTask)
      backgroundTask = .invalid
    }
  }
}

/// Messenger: Nachrichten mit Siri senden, auch in CarPlay, über das Senden
/// aus der Mitteilung (NotificationReply). Der Raum kommt aus
/// `conversationIdentifier` (Antwort auf eine vorgelesene Mitteilung) oder aus
/// der MXID, die die Notification Service Extension als `customIdentifier`
/// des Absenders gesetzt hat (dessen Einzelchat). Beides hat die Extension in
/// SiriConversations gespeichert; was dort fehlt, ist `.unsupported`.
/// Eine Person der App (`person:<Schlüssel>`, alle Netze) geht als Nutzlast
/// `client|person:<Schlüssel>|` an Dart, das den Kanal wie der Personen-Chat
/// wählt (lib/utils/siri_persons.dart). Ist `conversationIdentifier` eine
/// Person, geht die Antwort in ihren neuesten gespeicherten Einzelchat.
final class SiriMessageHandler: NSObject, INSendMessageIntentHandling {

  private func target(for intent: INSendMessageIntent) -> SiriConversations.Target? {
    SiriConversations.target(
      conversationIdentifier: intent.conversationIdentifier,
      recipientIds: (intent.recipients ?? []).map { $0.customIdentifier },
      in: SiriConversations.load(),
      persons: SiriConversations.loadPersons()
    )
  }

  func resolveRecipients(
    for intent: INSendMessageIntent,
    with completion: @escaping ([INSendMessageRecipientResolutionResult]) -> Void
  ) {
    let recipients = intent.recipients ?? []
    guard target(for: intent) != nil else {
      // Ohne Empfänger fragt Siri nach; Personen ohne bekannten Einzelchat
      // (z. B. aus dem Adressbuch) kann die App nicht anschreiben.
      completion(
        recipients.isEmpty
          ? [.needsValue()]
          : recipients.map { _ in .unsupported() })
      return
    }
    completion(
      recipients.isEmpty
        ? [.notRequired()]
        : recipients.map { .success(with: $0) })
  }

  func resolveContent(
    for intent: INSendMessageIntent,
    with completion: @escaping (INStringResolutionResult) -> Void
  ) {
    let text = intent.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    completion(text.isEmpty ? .needsValue() : .success(with: text))
  }

  func confirm(
    intent: INSendMessageIntent,
    completion: @escaping (INSendMessageIntentResponse) -> Void
  ) {
    completion(
      INSendMessageIntentResponse(
        code: target(for: intent) == nil ? .failure : .ready, userActivity: nil))
  }

  func handle(
    intent: INSendMessageIntent,
    completion: @escaping (INSendMessageIntentResponse) -> Void
  ) {
    let text = intent.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard let target = target(for: intent), !text.isEmpty else {
      completion(INSendMessageIntentResponse(code: .failure, userActivity: nil))
      return
    }
    // In die Warteschlange und gleich `.success`: gesendet wird im
    // Hintergrund (höchstens 28 s, wie die Antwort aus der Mitteilung).
    DispatchQueue.main.async {
      NotificationReply.shared.enqueueSiriReply(
        payload: target.replyPayload, text: text, thread: target.thread)
      completion(INSendMessageIntentResponse(code: .success, userActivity: nil))
    }
  }
}

// MARK: - Messenger: Sticker und Genmoji aus der Tastatur

/// Messenger (Eingabe): Flutter nimmt am iPhone nur Text von der Tastatur.
/// Sticker, Memoji und Genmoji kommen seit iOS 18 als `NSAdaptiveImageGlyph`,
/// und nur in Felder, die das melden. Das Eingabefeld von Flutter
/// (`FlutterTextInputView`, eine interne Klasse der Engine) bekommt hier zur
/// Laufzeit `supportsAdaptiveImageGlyph`,
/// `insertAdaptiveImageGlyph(_:replacementRange:)` und
/// `insertAttributedText(_:)`. Das Bild geht als PNG an Dart
/// (lib/person_chat/keyboard_stickers.dart), das es als Sticker schickt.
/// Bringt die Engine eine der Methoden selbst mit, bleibt ihre Fassung.
final class KeyboardStickerBridge {
  private static var channel: FlutterMethodChannel?
  private static var patched = false

  static func register(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.deltastone.messenger/keyboard_sticker",
      binaryMessenger: messenger
    )
    if #available(iOS 18.0, *) {
      patchTextInputView()
    }
  }

  @available(iOS 18.0, *)
  private static func patchTextInputView() {
    guard !patched, let cls = NSClassFromString("FlutterTextInputView") else { return }
    patched = true

    let supports: @convention(block) (AnyObject) -> Bool = { _ in true }
    class_addMethod(
      cls, NSSelectorFromString("supportsAdaptiveImageGlyph"),
      imp_implementationWithBlock(supports), "B@:"
    )
    let setSupports: @convention(block) (AnyObject, Bool) -> Void = { _, _ in }
    class_addMethod(
      cls, NSSelectorFromString("setSupportsAdaptiveImageGlyph:"),
      imp_implementationWithBlock(setSupports), "v@:B"
    )

    let insertGlyph: @convention(block) (AnyObject, AnyObject, AnyObject?) -> Void = {
      _, glyph, _ in
      if let glyph = glyph as? NSAdaptiveImageGlyph { send(glyph) }
    }
    class_addMethod(
      cls, NSSelectorFromString("insertAdaptiveImageGlyph:replacementRange:"),
      imp_implementationWithBlock(insertGlyph), "v@:@@"
    )

    // Falls UIKit den Glyph als Attributed String einfügt: Glyphen als
    // Sticker, der übrige Text wie getippt.
    let insertAttributed: @convention(block) (AnyObject, NSAttributedString) -> Void = {
      view, text in
      var plain = ""
      let whole = NSRange(location: 0, length: text.length)
      text.enumerateAttribute(.adaptiveImageGlyph, in: whole) { value, range, _ in
        if let glyph = value as? NSAdaptiveImageGlyph {
          send(glyph)
        } else {
          plain += (text.string as NSString).substring(with: range)
        }
      }
      if !plain.isEmpty { (view as? UIKeyInput)?.insertText(plain) }
    }
    class_addMethod(
      cls, NSSelectorFromString("insertAttributedText:"),
      imp_implementationWithBlock(insertAttributed), "v@:@"
    )
  }

  @available(iOS 18.0, *)
  private static func send(_ glyph: NSAdaptiveImageGlyph) {
    guard let channel,
      let image = stickerImage(in: glyph.imageContent),
      let png = UIImage(cgImage: image).pngData()
    else { return }
    channel.invokeMethod(
      "sticker",
      arguments: [
        "png": FlutterStandardTypedData(bytes: png),
        "w": image.width,
        "h": image.height,
        "description": glyph.contentDescription,
      ]
    )
  }

  /// Die HEIC-Datei eines Glyphs enthält mehrere Auflösungen: die größte bis
  /// 512 Pixel, sonst die kleinste.
  private static func stickerImage(in data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let images = (0..<CGImageSourceGetCount(source)).compactMap {
      CGImageSourceCreateImageAtIndex(source, $0, nil)
    }
    let fitting = images.filter { max($0.width, $0.height) <= 512 }
    if let best = fitting.max(by: { $0.width < $1.width }) { return best }
    return images.min(by: { $0.width < $1.width })
  }
}
