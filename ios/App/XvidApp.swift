import SwiftUI

@main struct XvidApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = XvidModel(identifier: NativeTransfers.appSession)
    var body: some Scene { WindowGroup { XvidView(model:model).task {
#if DEBUG
                if CommandLine.arguments.contains("--share-fixture") { model.export = ExportFile(url:URL(string:"https://x.com/example/status/123")!) }
#endif
            }.onOpenURL { url in if url.scheme == "xvid" { model.link = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name=="url"})?.value ?? ""; model.start() } } } }
}
final class BackgroundCompletion: @unchecked Sendable {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @MainActor func finish() { action() }
}
@MainActor final class AppDelegate: NSObject, UIApplicationDelegate {
    private var transfers: [String: NativeTransfers] = [:]
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard [NativeTransfers.appSession,NativeTransfers.shareSession].contains(identifier), let manager = try? NativeTransfers.shared(identifier: identifier) else { completionHandler(); return }
        transfers[identifier] = manager
        let finished = BackgroundCompletion(completionHandler)
        manager.handleEvents { Task { @MainActor in finished.finish() } }
    }
}
