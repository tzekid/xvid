import SwiftUI
import Photos
import UniformTypeIdentifiers

@MainActor final class XvidModel: ObservableObject {
    @Published var link = ""
    @Published var status = ""
    @Published var error: String?
    @Published var plan: ResolvedPlan?
    @Published var records: [TransferRecord] = []
    @Published var busy = false
    @Published var export: ExportFile?
    let transfers: NativeTransfers?
    private var work: Task<Void,Never>?
    private let resolver = NativeResolver()
    var onQueued: (() -> Void)?
    private var source = ""
    private var lastSubmitted: String?
    private var lastSubmission = Date.distantPast
    init(identifier: String) {
        do { transfers = try NativeTransfers.shared(identifier: identifier); transfers?.store.cleanCompleted() }
        catch { transfers = nil; self.error = error.localizedDescription }
    }
    func refresh() { records = transfers?.store.all() ?? [] }
    func start(_ raw: String? = nil, retry: TransferRecord? = nil) {
        guard !busy, transfers != nil else { return }
        let input = raw ?? link
        guard !(lastSubmitted == input && Date().timeIntervalSince(lastSubmission) < 1.0) else { return }
        lastSubmitted = input; lastSubmission = Date()
        work?.cancel(); error = nil; plan = nil; busy = true; status = "Finding media…"
        work = Task {
            defer { busy = false }
            do {
                source = try NativeResolver.link(in: input); link = source
                if PHPhotoLibrary.authorizationStatus(for: .addOnly) == .notDetermined { _ = await MediaSaver.permission() }
                let result = try await resolver.resolve(source)
                try Task.checkCancellation()
                if let retry {
                    guard let item = result.items.first(where: { $0.id == retry.item.id && $0.kind == retry.item.kind }), item.available else { throw XvidError.message("That item is no longer available in this post.") }
                    try queue(result, items: [item]); return
                }
                if result.requires_selection { plan = result; status = "Choose an item" }
                else { try queue(result, items: result.items) }
            } catch is CancellationError { status = "Cancelled" }
            catch { self.error = error.localizedDescription; status = "" }
        }
    }
    private func queue(_ plan: ResolvedPlan, items: [MediaItem]) throws {
        guard let transfers else { return }
        var queued: [UUID] = []
        do {
            for item in items where item.available { queued.append(try transfers.start(source: source, plan: plan, item: item)) }
            guard !queued.isEmpty else { throw XvidError.message("No supported originals are available.") }
        } catch { queued.forEach { transfers.cancel($0) }; throw error }
        self.plan = nil; status = "Downloading…"; refresh(); onQueued?()
    }
    func choose(_ item: MediaItem) {
        guard let plan, item.available, !busy else { return }
        busy = true
        defer { busy = false }
        do { try queue(plan, items: [item]) } catch { self.error = error.localizedDescription }
    }
    func cancelResolution() { work?.cancel(); plan = nil; busy = false; status = "Cancelled" }
    func save(_ record: TransferRecord) { work = Task { do { try await transfers?.saveExisting(record); refresh() } catch { self.error = error.localizedDescription } } }
}
struct ExportFile: Identifiable { let id = UUID(); let url: URL }
struct FileShare: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
struct XvidView: View {
    @ObservedObject var model: XvidModel
    var sharing = false
    var cancel: (() -> Void)?
    private let red = Color(red: 0.83, green: 0.15, blue: 0.09)
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("xvid").font(.system(size: 44, weight: .black, design: .rounded)).tracking(-3)
                    Circle().fill(red).frame(width: 8,height: 8).offset(x: -5,y: 13)
                    Spacer()
                    if sharing { Button("Cancel") { model.cancelResolution(); cancel?() } }
                }.frame(minHeight: 56)
                if !sharing {
                    TextField("X or Instagram link", text: $model.link).textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().padding(14).background(Color(uiColor: .secondarySystemBackground),in: RoundedRectangle(cornerRadius: 12)).onSubmit { model.start() }.accessibilityIdentifier("post-link")
                    PasteButton(payloadType: String.self) { values in if let value = values.first { model.start(value) } }.buttonBorderShape(.roundedRectangle(radius: 12)).controlSize(.large).tint(red).disabled(model.busy).accessibilityIdentifier("paste")
                    if !model.link.isEmpty { Button("Download") { model.start() }.buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius:12)).tint(red).controlSize(.large).disabled(model.busy).accessibilityIdentifier("download") }
                }
                if let error = model.error { Text(error).foregroundStyle(.red).accessibilityIdentifier("error") }
                if model.busy { HStack { ProgressView(); Text(model.status) }; if !sharing { Button("Cancel") { model.cancelResolution() } } }
                if let plan = model.plan {
                    Text("Choose an item").font(.title2.bold())
                    ForEach(plan.items) { item in
                        Button { model.choose(item) } label: {
                            HStack { Image(systemName: item.kind == "video" ? "video" : "photo"); Text("\(item.kind == "video" ? "Video" : "Photo") \(item.ordinal)"); Spacer(); if let height = item.height { Text("\(height)p").foregroundStyle(.secondary) }; if !item.available { Text("Unavailable").foregroundStyle(.secondary) } }.frame(minHeight: 44).padding(.horizontal,12)
                        }.buttonStyle(.bordered).disabled(!item.available).accessibilityIdentifier("item-\(item.ordinal)")
                    }
                }
                if !sharing && !model.records.isEmpty {
                    Divider(); Text("Downloads").font(.title2.bold())
                    ForEach(model.records) { record in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { Image(systemName: record.item.kind == "video" ? "video" : "photo"); Text(label(record.state)).fontWeight(.semibold); Spacer(); if let height = record.item.height { Text("\(height)p").font(.caption).foregroundStyle(.secondary) } }
                            if record.state == .downloading { ProgressView(value: record.progress) }
                            if let message = record.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                            HStack {
                                if [.downloading,.validating].contains(record.state) { Button("Cancel") { model.transfers?.cancel(record.id); model.refresh() } }
                                if [.failed,.cancelled].contains(record.state) { Button("Try again") { model.start(record.source, retry: record) }.disabled(model.busy) }
                                if record.state == .exportReady {
                                    Button("Save to Photos") { model.save(record) }
                                    if let url = model.transfers?.store.fileURL(record) { Button("Export original") { model.export = ExportFile(url:url) } }
                                }
                                if record.state == .saving { Text("If interrupted, check Photos before saving again.").font(.caption).foregroundStyle(.secondary) }
                            }.font(.subheadline)
                        }.padding(.vertical,8)
                        Divider()
                    }
                }
                if sharing && !model.busy && model.plan == nil && model.error == nil { Text(model.status.isEmpty ? "Reading link…" : model.status).foregroundStyle(.secondary) }
            }.padding(24)
        }.tint(red).sheet(item: $model.export) { FileShare(url: $0.url) }
        .task { while !Task.isCancelled { model.refresh(); try? await Task.sleep(for: .seconds(0.75)) } }
    }
    private func label(_ state: TransferRecord.State) -> String {
        switch state { case .downloading: "Downloading…"; case .validating: "Checking file…"; case .saving: "Saving to Photos…"; case .saved: "Saved to Photos"; case .failed: "Could not download"; case .cancelled: "Cancelled"; case .exportReady: "Original ready" }
    }
}
