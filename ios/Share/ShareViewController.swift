import UIKit
import SwiftUI
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let model = XvidModel(identifier: NativeTransfers.shareSession)
    private var loading: Task<Void,Never>?
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView:XvidView(model:model,sharing:true,cancel:{ [weak self] in self?.extensionContext?.cancelRequest(withError:CancellationError()) }))
        addChild(host); view.addSubview(host.view); host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([host.view.leadingAnchor.constraint(equalTo:view.leadingAnchor),host.view.trailingAnchor.constraint(equalTo:view.trailingAnchor),host.view.topAnchor.constraint(equalTo:view.topAnchor),host.view.bottomAnchor.constraint(equalTo:view.bottomAnchor)])
        host.didMove(toParent:self)
        preferredContentSize = CGSize(width:390,height:460)
        model.onQueued = { [weak self] in self?.extensionContext?.completeRequest(returningItems:nil) }
        loading = Task {
            do {
                let text = try await sharedLink()
                try Task.checkCancellation()
                model.start(text)
            } catch is CancellationError {} catch { model.error = "Share a public X or Instagram post link." }
        }
    }
    private func sharedLink() async throws -> String {
        let entries = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        for entry in entries {
            for provider in entry.attachments ?? [] {
                for type in [UTType.url.identifier,UTType.plainText.identifier] where provider.hasItemConformingToTypeIdentifier(type) {
                    let text: String = try await withCheckedThrowingContinuation { continuation in
                        provider.loadItem(forTypeIdentifier:type,options:nil) { object,error in
                            if let url = object as? URL { continuation.resume(returning:url.absoluteString) }
                            else if let string = object as? String { continuation.resume(returning:string) }
                            else { continuation.resume(throwing:error ?? XvidError.message("Unsupported shared content.")) }
                        }
                    }
                    if let link = try? NativeResolver.link(in:text) { return link }
                }
            }
            if let text = entry.attributedContentText?.string, let link = try? NativeResolver.link(in:text) { return link }
        }
        throw XvidError.message("No supported link.")
    }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); loading?.cancel(); model.cancelResolution() }
}
