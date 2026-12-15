// Folder Icon Picker
// Pick an icon for one or more folders from your "Mac Icons" iCloud folder or from
// macOSicons.com, save downloads into "Mac Icons", and apply it. No admin rights needed.
// Apple Intelligence (on-device) suggests search ideas from the folder's name.
//
// Usage:
//   FolderIconPicker <folder>...                 open the picker for these folders
//   FolderIconPicker --apply <image> <folder>... set an icon without the UI
//   FolderIconPicker --remove <folder>...        remove custom icons without the UI
//   FolderIconPicker --suggest <folder>          print Apple Intelligence search ideas

import AppKit
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Settings

let iconsDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Mac Icons", isDirectory: true)
let imageExtensions: Set<String> = ["icns", "png", "jpg", "jpeg", "ico", "heic", "tif", "tiff", "gif", "webp"]
let searchEndpoint = URL(string: "https://api.macosicons.com/api/search")!

/// Safety limits for anything that comes from the internet or disk.
enum Limits {
    static let apiResponseBytes = 2_000_000
    static let thumbnailBytes = 3_000_000
    static let iconBytes = 25_000_000
    static let localFileBytes = 40_000_000
    static let maxPixels = 4096          // per side, per image representation
    static let requestTimeout: TimeInterval = 20
    static let downloadTimeout: TimeInterval = 90
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// MARK: - Network safety

/// Only plain public https addresses: no local network, IP literals, odd ports or credentials.
func isSafeRemoteURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https",
          let host = url.host?.lowercased(), host.contains("."),
          url.user == nil, url.password == nil,
          url.port == nil || url.port == 443 else { return false }
    let blockedSuffixes = [".local", ".localhost", ".internal", ".lan", ".home", ".home.arpa", ".corp"]
    if host == "localhost" || blockedSuffixes.contains(where: host.hasSuffix) { return false }
    if host.contains(":") || host.hasPrefix("[") { return false }                      // IPv6 literal
    if host.split(separator: ".").allSatisfy({ Int($0) != nil }) { return false }      // IPv4 literal
    return true
}

/// Refuses redirects to unsafe addresses, and never lets the API key follow a redirect off-site.
final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, isSafeRemoteURL(url) else { return completionHandler(nil) }
        let carriesKey = task.originalRequest?.value(forHTTPHeaderField: "x-api-key") != nil
        if carriesKey && url.host?.lowercased() != searchEndpoint.host { return completionHandler(nil) }
        completionHandler(request)
    }
}

/// Ephemeral session: no cookies, no disk cache, strict timeouts.
let network: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = Limits.requestTimeout
    config.timeoutIntervalForResource = Limits.downloadTimeout
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCache = nil
    config.tlsMinimumSupportedProtocolVersion = .TLSv12
    return URLSession(configuration: config, delegate: RedirectGuard(), delegateQueue: nil)
}()

/// Download with a hard size cap, so a bad or huge response can't exhaust memory.
func fetch(_ request: URLRequest, maxBytes: Int) async throws -> (Data, Int) {
    guard let url = request.url, isSafeRemoteURL(url) else { throw AppError("Blocked an unsafe web address.") }
    let (bytes, response) = try await network.bytes(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if response.expectedContentLength > Int64(maxBytes) { throw AppError("The download was too large.") }
    var data = Data()
    data.reserveCapacity(min(max(Int(response.expectedContentLength), 0), maxBytes))
    var chunk = [UInt8]()
    chunk.reserveCapacity(65_536)
    for try await byte in bytes {
        chunk.append(byte)
        if chunk.count == 65_536 {
            data.append(contentsOf: chunk); chunk.removeAll(keepingCapacity: true)
            if data.count > maxBytes { throw AppError("The download was too large.") }
        }
    }
    data.append(contentsOf: chunk)
    if data.count > maxBytes { throw AppError("The download was too large.") }
    return (data, status)
}

// MARK: - Image safety

enum ImageKind: String { case icns, png, jpg, gif, webp, tiff, heic }

/// Identify an image by its first bytes rather than trusting a URL or file name.
func imageKind(of data: Data) -> ImageKind? {
    let b = [UInt8](data.prefix(12))
    func starts(_ sig: [UInt8], at offset: Int = 0) -> Bool {
        b.count >= offset + sig.count && Array(b[offset..<offset + sig.count]) == sig
    }
    if starts([0x69, 0x63, 0x6E, 0x73]) { return .icns }                        // "icns"
    if starts([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
    if starts([0xFF, 0xD8, 0xFF]) { return .jpg }
    if starts([0x47, 0x49, 0x46, 0x38]) { return .gif }
    if starts([0x52, 0x49, 0x46, 0x46]) && starts([0x57, 0x45, 0x42, 0x50], at: 8) { return .webp }
    if starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return .tiff }
    if starts([0x66, 0x74, 0x79, 0x70], at: 4) { return .heic }                 // ISO media "ftyp"
    return nil
}

/// Decode only recognised image formats with sane dimensions.
func safeImage(from data: Data) -> NSImage? {
    guard imageKind(of: data) != nil, let image = NSImage(data: data) else { return nil }
    return isSaneImage(image) ? image : nil
}

func isSaneImage(_ image: NSImage) -> Bool {
    !image.representations.isEmpty && image.representations.allSatisfy {
        $0.pixelsWide <= Limits.maxPixels && $0.pixelsHigh <= Limits.maxPixels
    }
}

/// Load a local image file, skipping anything unexpectedly huge or not really an image.
func safeImage(at url: URL) -> NSImage? {
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard size <= Limits.localFileBytes else { return nil }
    if url.pathExtension.lowercased() == "ico" {           // .ico has no strong signature
        guard let image = NSImage(contentsOf: url) else { return nil }
        return isSaneImage(image) ? image : nil
    }
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
    return safeImage(from: data)
}

// MARK: - Folders

/// Accept only real, existing folders: not app bundles or other packages, not system locations.
func validFolders(_ paths: [String]) -> [URL] {
    let blockedRoots = ["/System", "/Library", "/bin", "/sbin", "/usr", "/private/var/db", "/Applications"]
    return paths.compactMap { path -> URL? in
        guard path.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
              !NSWorkspace.shared.isFilePackage(atPath: url.path) else { return nil }
        let resolved = url.resolvingSymlinksInPath().path
        if url.path == "/" || blockedRoots.contains(where: { resolved == $0 || resolved.hasPrefix($0 + "/") }) {
            return nil
        }
        return url
    }
}

@discardableResult
func setIcon(_ image: NSImage?, on folders: [URL]) -> [String] {
    var failures: [String] = []
    for folder in folders {
        if NSWorkspace.shared.setIcon(image, forFile: folder.path, options: []) {
            NSWorkspace.shared.noteFileSystemChanged(folder.path)
        } else {
            failures.append(folder.lastPathComponent)
        }
    }
    return failures
}

/// Turn a folder name like "01 - Projects_2025" into a search term like "Projects".
func searchTerm(for folder: URL) -> String {
    folder.lastPathComponent
        .replacingOccurrences(of: "_", with: " ")
        .components(separatedBy: CharacterSet.letters.inverted)
        .filter { !$0.isEmpty }
        .joined(separator: " ")
}

/// Make a remote icon name safe to use as a file name: no path separators, control
/// characters or leading dots, and a sensible length.
func safeFileName(_ name: String) -> String {
    let unsafe = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.illegalCharacters)
    var cleaned = name.unicodeScalars.map { unsafe.contains($0) ? " " : String($0) }.joined()
    cleaned = cleaned.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-")))
    if cleaned.isEmpty { cleaned = "Icon" }
    return String(cleaned.prefix(80))
}

/// Save a downloaded icon into Mac Icons. Never overwrites or follows an existing file or
/// link, and refuses to write anywhere outside the Mac Icons folder.
func saveToLibrary(_ data: Data, name: String, kind: ImageKind) throws -> URL {
    try FileManager.default.createDirectory(at: iconsDir, withIntermediateDirectories: true)
    let base = safeFileName(name)
    let dir = iconsDir.standardizedFileURL
    for n in 1...200 {
        let fileName = n == 1 ? "\(base).\(kind.rawValue)" : "\(base) \(n).\(kind.rawValue)"
        let url = dir.appendingPathComponent(fileName).standardizedFileURL
        guard url.deletingLastPathComponent().path == dir.path else { throw AppError("Unsafe file name.") }
        if let existing = try? Data(contentsOf: url), existing == data { return url }
        do {
            try data.write(to: url, options: .withoutOverwriting)   // O_EXCL: fails if anything is there
            return url
        } catch CocoaError.fileWriteFileExists {
            continue
        }
    }
    throw AppError("Couldn’t find a free file name in Mac Icons.")
}

// MARK: - Apple Intelligence suggestions (runs on-device)

/// Ask the on-device Apple Intelligence model for icon search terms that suit a folder.
/// Returns [] if Apple Intelligence is off, unsupported or still downloading.
/// The reply is only ever used as search text, never as a command or file path.
func suggestSearchTerms(for folder: URL) async -> [String] {
    #if canImport(FoundationModels)
    if #available(macOS 26.0, *) {
        guard case .available = SystemLanguageModel.default.availability else { return [] }
        let session = LanguageModelSession(instructions: """
            You help someone pick an icon for a folder on their Mac. Given the folder's name, \
            suggest 6 short search terms (1 or 2 words each) for an icon library of app and folder icons. \
            Think about what the folder probably contains and the objects or symbols that represent it, \
            rather than just repeating the words of the name. \
            Put the best match first. Reply with only the terms, separated by commas.
            """)
        let name = String(folder.lastPathComponent.prefix(100))
        let parent = String(folder.deletingLastPathComponent().lastPathComponent.prefix(100))
        let prompt = "Folder name: \(name)\nInside folder: \(parent)"
        guard let reply = try? await session.respond(to: prompt) else { return [] }
        return parseTerms(reply.content)
    }
    #endif
    return []
}

func parseTerms(_ text: String) -> [String] {
    var seen = Set<String>()
    let allowed = CharacterSet.alphanumerics.union(.whitespaces).union(CharacterSet(charactersIn: "&'-"))
    return text
        .components(separatedBy: CharacterSet(charactersIn: ",\n;"))
        .map { term in
            String(term.unicodeScalars.filter { allowed.contains($0) })
                .trimmingCharacters(in: CharacterSet.whitespaces.union(.decimalDigits).union(CharacterSet(charactersIn: "-'")))
        }
        .filter { !$0.isEmpty && $0.count <= 30 && seen.insert($0.lowercased()).inserted }
        .prefix(6)
        .map { $0 }
}

// MARK: - API key (stored in your login Keychain)

enum APIKey {
    static let service = "FolderIconPicker"
    static let account = "macosicons-api-key"

    /// Keys are plain printable ASCII; anything else (e.g. newlines) is rejected.
    static func isValid(_ key: String) -> Bool {
        (8...256).contains(key.count) && key.unicodeScalars.allSatisfy { $0.value > 32 && $0.value < 127 }
    }

    static func load() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let key = String(data: data, encoding: .utf8), isValid(key)
        else { return nil }
        return key
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard !key.isEmpty else { return true }
        guard isValid(key) else { return false }
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrLabel as String] = "Folder Icon Picker – macOSicons API key"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

// MARK: - Candidates

enum IconSource {
    case local(URL)
    case remote(icns: URL, thumbnail: URL?)
}

final class Candidate {
    let name: String
    let detail: String
    let source: IconSource
    var image: NSImage?
    var loading = false
    init(name: String, detail: String, source: IconSource) {
        self.name = name; self.detail = detail; self.source = source
    }
}

struct SearchResponse: Decodable {
    struct Hit: Decodable {
        let appName: String?
        let icnsUrl: String?
        let lowResPngUrl: String?
        let downloads: Int?
        let usersName: String?
    }
    let hits: [Hit]?
    let message: String?
}

func localCandidates(matching query: String) -> [Candidate] {
    let files = (try? FileManager.default.contentsOfDirectory(at: iconsDir, includingPropertiesForKeys: nil,
                                                              options: [.skipsHiddenFiles])) ?? []
    let words = query.lowercased().split(separator: " ").map(String.init)
    return files
        .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
        .filter { url in
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            return words.allSatisfy { name.contains($0) }
        }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        .map { Candidate(name: $0.deletingPathExtension().lastPathComponent, detail: "", source: .local($0)) }
}

func remoteCandidates(matching query: String, apiKey: String) async throws -> [Candidate] {
    var request = URLRequest(url: searchEndpoint)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
    request.setValue("FolderIconPicker/1.1", forHTTPHeaderField: "User-Agent")
    let body: [String: Any] = ["query": String(query.prefix(100)),
                               "searchOptions": ["hitsPerPage": 60, "page": 1]]
    request.httpBody = try JSONSerialization.data(withJSONObject: body)

    let (data, status) = try await fetch(request, maxBytes: Limits.apiResponseBytes)
    let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data)
    guard (200..<300).contains(status) else {
        if status == 401 || status == 403 { throw AppError("macOSicons rejected the API key – click “API Key” to update it.") }
        if status == 429 { throw AppError("macOSicons rate limit reached – try again shortly.") }
        throw AppError("macOSicons search failed (HTTP \(status)).")   // don't echo server text
    }
    return (decoded?.hits ?? []).prefix(100).compactMap { hit in
        guard let rawName = hit.appName, let icns = hit.icnsUrl.flatMap(URL.init(string:)),
              isSafeRemoteURL(icns) else { return nil }
        let name = String(rawName.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(60).map(Character.init))
        var detail = ""
        if let user = hit.usersName?.prefix(30), !user.isEmpty { detail = String(user) }
        if let d = hit.downloads { detail += detail.isEmpty ? "↓ \(d)" : "  ·  ↓ \(d)" }
        let thumb = hit.lowResPngUrl.flatMap(URL.init(string:)).flatMap { isSafeRemoteURL($0) ? $0 : nil }
        return Candidate(name: name, detail: detail, source: .remote(icns: icns, thumbnail: thumb))
    }
}

// MARK: - Styling helpers

func symbol(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .regular) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: weight))
}

func button(_ title: String, symbolName: String, target: AnyObject, action: Selector) -> NSButton {
    let b = NSButton(title: title, image: symbol(symbolName) ?? NSImage(), target: target, action: action)
    b.imagePosition = .imageLeading
    b.bezelStyle = .push
    b.controlSize = .large
    return b
}

/// A rounded tile that highlights on hover and shows selection with an accent ring.
final class TileView: NSView {
    var isHovered = false { didSet { needsDisplay = true } }
    var isSelected = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
    }
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let bg: NSColor = isSelected ? .controlAccentColor.withAlphaComponent(0.18)
            : isHovered ? .labelColor.withAlphaComponent(0.06) : .clear
        layer?.backgroundColor = bg.cgColor
        layer?.borderWidth = isSelected ? 2 : 0
        layer?.borderColor = NSColor.controlAccentColor.cgColor
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
}

/// Capsule-shaped suggestion button.
final class ChipButton: NSButton {
    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        wantsLayer = true
        layer?.cornerCurve = .continuous
        font = .systemFont(ofSize: 12, weight: .medium)
        contentTintColor = .controlAccentColor
        setButtonType(.momentaryChange)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        return NSSize(width: s.width + 22, height: 26)
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.cornerRadius = bounds.height / 2
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isHighlighted ? 0.28 : 0.13).cgColor
    }
}

// MARK: - Grid item & section header

final class IconItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("IconItem")
    let tile = TileView()
    let iconView = NSImageView()
    let titleLabel = NSTextField(labelWithString: "")
    let detailLabel = NSTextField(labelWithString: "")

    override func loadView() {
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        iconView.shadow = shadow
        for label in [titleLabel, detailLabel] {
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
        }
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        detailLabel.font = .systemFont(ofSize: 10)
        detailLabel.textColor = .secondaryLabelColor
        for sub in [iconView, titleLabel, detailLabel] as [NSView] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            tile.addSubview(sub)
        }
        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: tile.topAnchor, constant: 12),
            iconView.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 84),
            iconView.heightAnchor.constraint(equalToConstant: 84),
            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -6),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            detailLabel.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 6),
            detailLabel.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -6),
        ])
        view = tile
    }

    func setImage(_ image: NSImage?, animated: Bool) {
        if let image {
            iconView.image = image
            iconView.contentTintColor = nil
            if animated {
                iconView.alphaValue = 0
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    iconView.animator().alphaValue = 1
                }
            }
        } else {
            iconView.image = symbol("photo", size: 34, weight: .light)
            iconView.contentTintColor = .quaternaryLabelColor
        }
    }

    override var isSelected: Bool { didSet { tile.isSelected = isSelected } }
    override func prepareForReuse() {
        super.prepareForReuse()
        tile.isHovered = false
        iconView.alphaValue = 1
    }
}

final class SectionHeader: NSView, NSCollectionViewElement {
    static let id = NSUserInterfaceItemIdentifier("SectionHeader")
    let iconView = NSImageView()
    let label = NSTextField(labelWithString: "")
    let countLabel = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        countLabel.font = .systemFont(ofSize: 12)
        countLabel.textColor = .tertiaryLabelColor
        iconView.contentTintColor = .secondaryLabelColor
        let stack = NSStackView(views: [iconView, label, countLabel])
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Picker window

@MainActor
final class PickerController: NSObject, NSWindowDelegate, NSCollectionViewDataSource,
                              NSCollectionViewDelegate, NSCollectionViewDelegateFlowLayout, NSSearchFieldDelegate {
    let folders: [URL]
    let window: NSWindow
    let searchField = NSSearchField()
    let collectionView = NSCollectionView()
    let statusLabel = NSTextField(labelWithString: "")
    let spinner = NSProgressIndicator()
    let emptyLabel = NSTextField(labelWithString: "")
    let suggestionRow = NSStackView()
    var applyButton: NSButton!
    var library: [Candidate] = []
    var remote: [Candidate] = []
    var generation = 0
    var searchTask: Task<Void, Never>?
    /// The API key, read from the Keychain once per launch and off the main thread
    /// (macOS may show a Keychain permission prompt, which must not freeze the window).
    var cachedKey: String??

    func apiKey() async -> String? {
        if let cachedKey { return cachedKey }
        let key = await Task.detached { APIKey.load() }.value
        cachedKey = .some(key)
        return key
    }

    static let sectionTitles = ["Your Library", "macOSicons"]
    static let sectionSymbols = ["icloud", "globe"]

    init(folders: [URL]) {
        self.folders = folders
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 660),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Folder Icon Picker"
        window.minSize = NSSize(width: 600, height: 440)
        window.delegate = self
        window.isReleasedWhenClosed = false
        buildUI()
        searchField.stringValue = folders.first.map(searchTerm(for:)) ?? ""
        runSearch(immediately: true)
        loadSuggestions()
    }

    func candidates(in section: Int) -> [Candidate] { section == 0 ? library : remote }

    // MARK: Layout

    func buildUI() {
        let root = NSVisualEffectView()
        root.material = .underWindowBackground
        root.blendingMode = .behindWindow
        root.state = .followsWindowActiveState
        window.contentView = root

        // Header: folder icon + title
        let folderIcon = NSImageView(image: folders.first.map { NSWorkspace.shared.icon(forFile: $0.path) }
                                     ?? NSWorkspace.shared.icon(for: .folder))
        folderIcon.imageScaling = .scaleProportionallyUpOrDown
        let title = NSTextField(labelWithString: "Choose an icon")
        title.font = .systemFont(ofSize: 22, weight: .bold)
        let target = folders.count == 1 ? "for “\(folders[0].lastPathComponent)”" : "for \(folders.count) folders"
        let subtitle = NSTextField(labelWithString: target)
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingMiddle
        subtitle.toolTip = folders.map(\.path).joined(separator: "\n")
        let titles = NSStackView(views: [title, subtitle])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 1
        let header = NSStackView(views: [folderIcon, titles])
        header.spacing = 12

        // Search
        searchField.placeholderString = "Search your library and macOSicons"
        searchField.controlSize = .large
        searchField.font = .systemFont(ofSize: 15)
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = false
        searchField.target = self
        searchField.action = #selector(searchChanged)

        suggestionRow.orientation = .horizontal
        suggestionRow.spacing = 8

        // Grid
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 128, height: 150)
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 6
        layout.sectionInset = NSEdgeInsets(top: 4, left: 14, bottom: 14, right: 14)
        collectionView.collectionViewLayout = layout
        collectionView.register(IconItem.self, forItemWithIdentifier: IconItem.id)
        collectionView.register(SectionHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
                                withIdentifier: SectionHeader.id)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = true
        collectionView.allowsEmptySelection = true
        collectionView.backgroundColors = [.clear]
        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(doubleClicked(_:)))
        doubleClick.numberOfClicksRequired = 2
        doubleClick.delaysPrimaryMouseButtonEvents = false
        collectionView.addGestureRecognizer(doubleClick)

        let scroll = NSScrollView()
        scroll.documentView = collectionView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false

        let gridBackground = NSBox()
        gridBackground.boxType = .custom
        gridBackground.cornerRadius = 16
        gridBackground.borderWidth = 0
        gridBackground.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.55)

        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true

        // Status + footer
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let status = NSStackView(views: [spinner, statusLabel])
        status.spacing = 6

        let chooseButton = button("Choose File…", symbolName: "photo.on.rectangle", target: self, action: #selector(chooseFile))
        let removeButton = button("Remove Icon", symbolName: "arrow.uturn.backward", target: self, action: #selector(removeIcon))
        let keyButton = button("API Key", symbolName: "key", target: self, action: #selector(editAPIKey))
        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancelButton.controlSize = .large
        cancelButton.keyEquivalent = "\u{1b}"
        applyButton = NSButton(title: "Apply Icon", target: self, action: #selector(applySelected))
        applyButton.controlSize = .large
        applyButton.keyEquivalent = "\r"
        applyButton.isEnabled = false

        let left = NSStackView(views: [chooseButton, removeButton, keyButton])
        let right = NSStackView(views: [cancelButton, applyButton])

        for v in [header, searchField, suggestionRow, gridBackground, scroll, emptyLabel, status, left, right] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        let pad: CGFloat = 20
        NSLayoutConstraint.activate([
            folderIcon.widthAnchor.constraint(equalToConstant: 48),
            folderIcon.heightAnchor.constraint(equalToConstant: 48),
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 38),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad),
            header.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -pad),

            searchField.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -pad),

            suggestionRow.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            suggestionRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad),
            suggestionRow.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -pad),
            suggestionRow.heightAnchor.constraint(equalToConstant: 26),

            gridBackground.topAnchor.constraint(equalTo: suggestionRow.bottomAnchor, constant: 12),
            gridBackground.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad),
            gridBackground.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -pad),
            scroll.topAnchor.constraint(equalTo: gridBackground.topAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: gridBackground.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: gridBackground.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: gridBackground.bottomAnchor, constant: -2),
            emptyLabel.centerXAnchor.constraint(equalTo: gridBackground.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: gridBackground.centerYAnchor),

            status.topAnchor.constraint(equalTo: gridBackground.bottomAnchor, constant: 8),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad + 4),
            status.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -pad),

            left.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 10),
            left.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad),
            left.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -pad),
            right.centerYAnchor.constraint(equalTo: left.centerYAnchor),
            right.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -pad),
            right.leadingAnchor.constraint(greaterThanOrEqualTo: left.trailingAnchor, constant: 12),
        ])
    }

    func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(searchField)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Apple Intelligence suggestions

    func loadSuggestions() {
        guard let folder = folders.first else { return }
        let sparkle = NSImageView(image: symbol("sparkles", size: 14, weight: .medium) ?? NSImage())
        sparkle.contentTintColor = .systemPurple
        let thinking = NSTextField(labelWithString: "Apple Intelligence is thinking of ideas…")
        thinking.font = .systemFont(ofSize: 12)
        thinking.textColor = .secondaryLabelColor
        suggestionRow.setViews([sparkle, thinking], in: .leading)
        Task { @MainActor in
            let terms = await suggestSearchTerms(for: folder)
            guard !terms.isEmpty else {
                let hint = NSTextField(labelWithString: "Tip: try searching for what’s inside the folder, e.g. “camera” or “invoice”.")
                hint.font = .systemFont(ofSize: 12)
                hint.textColor = .tertiaryLabelColor
                self.suggestionRow.setViews([hint], in: .leading)
                return
            }
            let chips = terms.map { term -> NSButton in
                let chip = ChipButton(title: term, target: self, action: #selector(self.suggestionClicked(_:)))
                chip.toolTip = "Search for “\(term)”"
                return chip
            }
            let label = NSTextField(labelWithString: "Ideas")
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.textColor = .secondaryLabelColor
            self.suggestionRow.setViews([sparkle, label] + chips, in: .leading)
        }
    }

    @objc func suggestionClicked(_ sender: NSButton) {
        searchField.stringValue = sender.title
        runSearch(immediately: true)
    }

    // MARK: Searching

    @objc func searchChanged() { runSearch(immediately: false) }
    func controlTextDidChange(_ obj: Notification) { runSearch(immediately: false) }

    func runSearch(immediately: Bool) {
        searchTask?.cancel()
        generation += 1
        let gen = generation
        let query = String(searchField.stringValue.trimmingCharacters(in: .whitespaces).prefix(100))
        searchTask = Task { @MainActor in
            if !immediately {
                try? await Task.sleep(nanoseconds: 400_000_000)
                if Task.isCancelled { return }
            }
            self.library = localCandidates(matching: query)
            self.remote = []
            self.reload()
            guard !query.isEmpty else {
                self.setStatus("\(self.library.count) icons in your library", busy: false)
                return
            }
            guard let key = await self.apiKey(), gen == self.generation else {
                if gen != self.generation { return }
                self.setStatus("Add your macOSicons API key to search online too", busy: false)
                return
            }
            self.setStatus("Searching macOSicons…", busy: true)
            do {
                let found = try await remoteCandidates(matching: query, apiKey: key)
                guard gen == self.generation else { return }
                self.remote = found
                self.reload(onlyRemote: true)
                self.setStatus("\(self.library.count) in your library  ·  \(found.count) on macOSicons", busy: false)
            } catch {
                guard gen == self.generation, !Task.isCancelled else { return }
                self.setStatus(error.localizedDescription, busy: false)
            }
        }
    }

    func reload(onlyRemote: Bool = false) {
        if onlyRemote {
            collectionView.reloadSections(IndexSet(integer: 1))
        } else {
            collectionView.reloadData()
        }
        updateApplyButton()
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        emptyLabel.stringValue = query.isEmpty ? "Your Mac Icons folder is empty" : "No icons match “\(query)”"
        emptyLabel.isHidden = !(library.isEmpty && remote.isEmpty)
        for candidate in library + remote { loadThumbnail(candidate) }
    }

    func setStatus(_ text: String, busy: Bool) {
        statusLabel.stringValue = text
        busy ? spinner.startAnimation(nil) : spinner.stopAnimation(nil)
    }

    func loadThumbnail(_ candidate: Candidate) {
        guard candidate.image == nil, !candidate.loading else { return }
        candidate.loading = true
        Task { @MainActor in
            var image: NSImage?
            switch candidate.source {
            case .local(let url):
                image = await Task.detached { safeImage(at: url) }.value
            case .remote(_, let thumb):
                if let thumb, let (data, status) = try? await fetch(URLRequest(url: thumb), maxBytes: Limits.thumbnailBytes),
                   (200..<300).contains(status) {
                    image = safeImage(from: data)
                }
            }
            candidate.image = image ?? NSWorkspace.shared.icon(for: .folder)
            for section in 0...1 {
                if let index = self.candidates(in: section).firstIndex(where: { $0 === candidate }),
                   let item = self.collectionView.item(at: IndexPath(item: index, section: section)) as? IconItem {
                    item.setImage(candidate.image, animated: true)
                }
            }
        }
    }

    // MARK: Collection view

    func numberOfSections(in cv: NSCollectionView) -> Int { 2 }

    func collectionView(_ cv: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        candidates(in: section).count
    }

    func collectionView(_ cv: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = cv.makeItem(withIdentifier: IconItem.id, for: indexPath) as! IconItem
        let candidate = candidates(in: indexPath.section)[indexPath.item]
        item.setImage(candidate.image, animated: false)
        item.titleLabel.stringValue = candidate.name
        item.detailLabel.stringValue = candidate.detail
        item.detailLabel.isHidden = candidate.detail.isEmpty
        item.view.toolTip = candidate.detail.isEmpty ? candidate.name : "\(candidate.name)\n\(candidate.detail)"
        return item
    }

    func collectionView(_ cv: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                        at indexPath: IndexPath) -> NSView {
        let header = cv.makeSupplementaryView(ofKind: kind, withIdentifier: SectionHeader.id, for: indexPath) as! SectionHeader
        header.label.stringValue = Self.sectionTitles[indexPath.section]
        header.iconView.image = symbol(Self.sectionSymbols[indexPath.section], size: 12, weight: .semibold)
        header.countLabel.stringValue = "\(candidates(in: indexPath.section).count)"
        return header
    }

    func collectionView(_ cv: NSCollectionView, layout: NSCollectionViewLayout,
                        referenceSizeForHeaderInSection section: Int) -> NSSize {
        candidates(in: section).isEmpty ? .zero : NSSize(width: cv.bounds.width, height: 34)
    }

    func collectionView(_ cv: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { updateApplyButton() }
    func collectionView(_ cv: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { updateApplyButton() }

    func updateApplyButton() { applyButton.isEnabled = !collectionView.selectionIndexPaths.isEmpty }

    @objc func doubleClicked(_ gesture: NSClickGestureRecognizer) {
        let point = gesture.location(in: collectionView)
        guard let path = collectionView.indexPathForItem(at: point) else { return }
        collectionView.selectionIndexPaths = [path]
        applySelected()
    }

    // MARK: Actions

    @objc func applySelected() {
        guard let path = collectionView.selectionIndexPaths.first,
              path.item < candidates(in: path.section).count else { return }
        let candidate = candidates(in: path.section)[path.item]
        applyButton.isEnabled = false
        Task { @MainActor in
            do {
                switch candidate.source {
                case .local(let url):
                    guard let image = safeImage(at: url) else { throw AppError("“\(url.lastPathComponent)” isn’t a usable image.") }
                    try self.apply(image)
                case .remote(let icns, _):
                    self.setStatus("Downloading “\(candidate.name)”…", busy: true)
                    let (data, status) = try await fetch(URLRequest(url: icns), maxBytes: Limits.iconBytes)
                    guard (200..<300).contains(status) else { throw AppError("Couldn’t download that icon (HTTP \(status)).") }
                    guard let kind = imageKind(of: data), let image = safeImage(from: data) else {
                        throw AppError("That download wasn’t a valid icon, so it was discarded.")
                    }
                    _ = try saveToLibrary(data, name: candidate.name, kind: kind)
                    try self.apply(image)
                }
            } catch {
                self.setStatus(error.localizedDescription, busy: false)
                self.updateApplyButton()
            }
        }
    }

    func apply(_ image: NSImage) throws {
        let failures = setIcon(image, on: folders)
        guard failures.isEmpty else { throw AppError("Couldn’t set the icon on: \(failures.joined(separator: ", "))") }
        NSApp.terminate(nil)
    }

    @objc func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.directoryURL = iconsDir
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            guard let image = safeImage(at: url) else {
                self.setStatus("“\(url.lastPathComponent)” isn’t a usable image.", busy: false); return
            }
            do { try self.apply(image) } catch { self.setStatus(error.localizedDescription, busy: false) }
        }
    }

    @objc func removeIcon() {
        let failures = setIcon(nil, on: folders)
        if failures.isEmpty { NSApp.terminate(nil) }
        else { setStatus("Couldn’t remove the icon from: \(failures.joined(separator: ", "))", busy: false) }
    }

    @objc func editAPIKey() {
        let alert = NSAlert()
        alert.messageText = "macOSicons API Key"
        alert.informativeText = "Create an account at macosicons.com and request a key in your account settings. "
            + "It’s stored in your login Keychain and only ever sent to api.macosicons.com."
        alert.icon = symbol("key.fill", size: 32)
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = cachedKey??.isEmpty == false ? "Paste a new key to replace the saved one" : "Paste your API key"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove Saved Key")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            if response == .alertThirdButtonReturn {
                APIKey.save("")
                self.cachedKey = .some(nil)
                self.runSearch(immediately: true)
                return
            }
            guard response == .alertFirstButtonReturn else { return }
            let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty, APIKey.save(key) {
                self.cachedKey = .some(key)
                self.runSearch(immediately: true)
            } else {
                self.setStatus("That doesn’t look like a valid API key – nothing was saved.", busy: false)
            }
        }
    }

    @objc func cancel() { NSApp.terminate(nil) }
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var picker: PickerController?
    let initialFolders: [URL]

    init(folders: [URL]) { initialFolders = folders }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        var folders = initialFolders
        if folders.isEmpty {
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = true
            panel.prompt = "Choose"
            panel.message = "Choose the folders to change the icon of"
            guard panel.runModal() == .OK else { NSApp.terminate(nil); return }
            folders = validFolders(panel.urls.map(\.path))
            guard !folders.isEmpty else { NSApp.terminate(nil); return }
        }
        picker = PickerController(folders: folders)
        picker?.show()
    }

    func makeMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Folder Icon Picker", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}

// MARK: - Entry point

// Ignore the "-psn_…" argument older launch paths may add.
let args = Array(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") })

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1)
}

switch args.first {
case "--apply":
    guard args.count >= 3 else { fail("Usage: --apply <image> <folder>...") }
    guard let image = safeImage(at: URL(fileURLWithPath: args[1])) else { fail("Can’t use image \(args[1])") }
    let folders = validFolders(Array(args.dropFirst(2)))
    guard !folders.isEmpty else { fail("No valid folders given.") }
    exit(setIcon(image, on: folders).isEmpty ? 0 : 1)
case "--remove":
    let folders = validFolders(Array(args.dropFirst()))
    guard !folders.isEmpty else { fail("No valid folders given.") }
    exit(setIcon(nil, on: folders).isEmpty ? 0 : 1)
case "--suggest":
    guard args.count == 2 else { fail("Usage: --suggest <folder>") }
    let folder = URL(fileURLWithPath: args[1])
    Task {
        let terms = await suggestSearchTerms(for: folder)
        print(terms.isEmpty ? "(no suggestions – Apple Intelligence unavailable?)" : terms.joined(separator: ", "))
        exit(0)
    }
    dispatchMain()
default:
    break
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate(folders: validFolders(args))
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
