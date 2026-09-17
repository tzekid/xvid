import XCTest
@testable import Xvid
final class ResolverTests: XCTestCase {
    func testXUsesSharedZigParserAndChoosesHighestOriginal() async throws {
        let payload = try Data(contentsOf: Bundle(for: Self.self).url(forResource:"fixture-x",withExtension:"json")!)
        let resolver = NativeResolver { request in
            if request.url.contains("activate") { return MetadataResponse(status:200,body:Data("{\"guest_token\":\"fixture\"}".utf8)) }
            return MetadataResponse(status:200,body:payload)
        }
        let plan = try await resolver.resolve("https://x.com/example/status/123")
        XCTAssertEqual(plan.provider,"x"); XCTAssertEqual(plan.items.count,1); XCTAssertEqual(plan.items[0].height,1080); XCTAssertFalse(plan.requires_selection)
    }
    func testInstagramUsesSharedZigParser() async throws {
        let payload = try Data(contentsOf: Bundle(for: Self.self).url(forResource:"fixture-instagram",withExtension:"json")!)
        let resolver = NativeResolver { _ in MetadataResponse(status:200,body:payload) }
        let plan = try await resolver.resolve("https://instagram.com/p/AbC/")
        XCTAssertEqual(plan.provider,"instagram");XCTAssertEqual(plan.items[0].height,1080)
    }
    func testInstagramShareLinkNeedsAnOwnedRedirectToIdentifyThePost() async throws {
        let payload = try Data(contentsOf: Bundle(for: Self.self).url(forResource:"fixture-instagram",withExtension:"json")!)
        let resolver = NativeResolver { request in
            if request.url.contains("/share/") { return MetadataResponse(status:302,body:Data(),location:"https://www.instagram.com/p/AbC/") }
            return MetadataResponse(status:200,body:payload)
        }
        let plan = try await resolver.resolve("https://instagram.com/share/ShareToken/")
        XCTAssertEqual(plan.items[0].height,1080)
    }
    func testRedirectCannotReplaceAnExplicitInstagramPost() async throws {
        let payload = try Data(contentsOf: Bundle(for: Self.self).url(forResource:"fixture-instagram",withExtension:"json")!)
        let resolver = NativeResolver { request in
            if request.url.contains("/p/Expected/") { return MetadataResponse(status:302,body:Data(),location:"https://www.instagram.com/p/AbC/") }
            return MetadataResponse(status:200,body:payload)
        }
        do { _ = try await resolver.resolve("https://instagram.com/p/Expected/");XCTFail("Redirect substituted a different post") } catch {}
    }
    func testUntrustedInputAndMediaDestinationsAreRejected() async throws {
        XCTAssertThrowsError(try NativeResolver.link(in:"https://x.com.attacker.test/status/123"))
        XCTAssertFalse(NativeResolver.mediaAllowed(URL(string:"https://video.twimg.com.attacker.test/a.mp4")!,provider:"x",kind:"video"))
        XCTAssertFalse(NativeResolver.mediaAllowed(URL(string:"http://127.0.0.1/a.mp4")!,provider:"instagram",kind:"video"))
    }
    func testUnknownProviderPayloadDoesNotBecomeMedia() async {
        let resolver = NativeResolver { _ in MetadataResponse(status:200,body:Data("{}".utf8)) }
        do { _ = try await resolver.resolve("https://instagram.com/p/AbC/"); XCTFail("Invalid payload accepted") } catch {}
    }
}

final class FixtureMediaProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "video.twimg.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            if request.url?.lastPathComponent == "expired.mp4" {
                client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:403,httpVersion:"HTTP/1.1",headerFields:nil)!,cacheStoragePolicy:.notAllowed)
                client?.urlProtocol(self,didLoad:Data("expired".utf8))
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            let bytes = try Data(contentsOf:Bundle(for:ResolverTests.self).url(forResource:"fixture-video",withExtension:"mp4")!)
            let response = HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"video/mp4","Content-Length":String(bytes.count)])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:bytes)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self,didFailWithError:error) }
    }
    override func stopLoading() {}
}
extension ResolverTests {
    func testExpiredOriginalRefreshesTheSameItemOnlyOnceAndSaves() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let payload = try Data(contentsOf:Bundle(for:Self.self).url(forResource:"fixture-x",withExtension:"json")!)
        let resolver = NativeResolver { request in
            if request.url.contains("activate") { return MetadataResponse(status:200,body:Data("{\"guest_token\":\"fixture\"}".utf8)) }
            return MetadataResponse(status:200,body:payload)
        }
        let plan = try await resolver.resolve("https://x.com/example/status/123")
        let best = try XCTUnwrap(plan.items.first)
        let expired = MediaItem(id:best.id,ordinal:best.ordinal,kind:best.kind,url:"https://video.twimg.com/expired.mp4",width:best.width,height:best.height)
        let store = try TransferStore(root:root)
        let config = URLSessionConfiguration.ephemeral;config.protocolClasses = [FixtureMediaProtocol.self]
        let transfers = NativeTransfers(store:store,identifier:UUID().uuidString,configuration:config,resolver:resolver)
        let id = try transfers.start(source:"https://x.com/example/status/123",plan:plan,item:expired)
        for _ in 0..<80 {
            if let record = store.get(id), [.saved,.failed,.exportReady].contains(record.state) {
                XCTAssertEqual(record.state,.saved,record.message ?? "Refresh did not complete")
                XCTAssertEqual(record.item.id,best.id);XCTAssertEqual(record.refreshAttempt,1)
                return
            }
            try await Task.sleep(for:.milliseconds(250))
        }
        XCTFail("Expired media recovery did not finish")
    }
    func testWrongResolutionCannotBeSavedOrOfferedForExport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = try TransferStore(root:root)
        let config = URLSessionConfiguration.ephemeral;config.protocolClasses = [FixtureMediaProtocol.self]
        let transfers = NativeTransfers(store:store,identifier:UUID().uuidString,configuration:config)
        let item = MediaItem(id:"mismatch",ordinal:1,kind:"video",url:"https://video.twimg.com/wrong.mp4",width:320,height:240)
        let plan = ResolvedPlan(provider:"x",title:"Fixture",requires_selection:false,items:[item])
        let id = try transfers.start(source:"https://x.com/example/status/123",plan:plan,item:item)
        for _ in 0..<80 {
            if let record = store.get(id), [.saved,.failed,.exportReady].contains(record.state) {
                XCTAssertEqual(record.state,.failed);XCTAssertNil(record.file)
                return
            }
            try await Task.sleep(for:.milliseconds(250))
        }
        XCTFail("Invalid media validation did not finish")
    }
    func testResolvedOriginalDownloadsValidatesAndSavesToPhotos() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let payload = try Data(contentsOf:Bundle(for:Self.self).url(forResource:"fixture-x",withExtension:"json")!)
        let resolver = NativeResolver { request in
            if request.url.contains("activate") { return MetadataResponse(status:200,body:Data("{\"guest_token\":\"fixture\"}".utf8)) }
            return MetadataResponse(status:200,body:payload)
        }
        let plan = try await resolver.resolve("https://x.com/example/status/123")
        let store = try TransferStore(root:root)
        let config = URLSessionConfiguration.ephemeral;config.protocolClasses = [FixtureMediaProtocol.self]
        let transfers = NativeTransfers(store:store,identifier:UUID().uuidString,configuration:config)
        let id = try transfers.start(source:"https://x.com/example/status/123",plan:plan,item:plan.items[0])
        for _ in 0..<80 {
            if let record = store.get(id), [.saved,.failed,.exportReady].contains(record.state) {
                XCTAssertEqual(record.state,.saved,record.message ?? "Photo import was not confirmed")
                XCTAssertNil(record.file)
                return
            }
            try await Task.sleep(for:.milliseconds(250))
        }
        XCTFail("The native transfer did not finish")
    }
}
extension ResolverTests {
    func testCarouselPreservesUnavailableItemsAndRequiresAChoice() async throws {
        let body = Data("""
        {"code":"AbC","media_type":8,"carousel_media_count":3,"carousel_media":[{"pk":"11","media_type":1,"image_versions2":{"candidates":[{"url":"https://s.cdninstagram.com/first.jpg","width":100,"height":100}]}},{"pk":"12","media_type":2},{"pk":"13","media_type":2,"video_versions":[{"url":"https://s.cdninstagram.com/third.mp4","width":1920,"height":1080}]}]}
        """.utf8)
        let resolver = NativeResolver { _ in MetadataResponse(status:200,body:body) }
        let plan = try await resolver.resolve("https://instagram.com/p/AbC/?img_index=3")
        XCTAssertTrue(plan.requires_selection);XCTAssertEqual(plan.items.map(\.id),["11","12","13"])
        XCTAssertFalse(plan.items[1].available);XCTAssertEqual(plan.items[2].ordinal,3)
    }
    func testCancellationStopsBeforeAnotherProviderRequest() async throws {
        let resolver = NativeResolver { _ in try await Task.sleep(for:.seconds(10)); return MetadataResponse(status:200,body:Data()) }
        let task = Task { try await resolver.resolve("https://instagram.com/p/AbC/") }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled resolver completed") } catch is CancellationError {} catch { XCTFail("Cancellation changed into a provider error") }
    }
    func testOversizeResponseIsRejectedAcrossTheCBridge() async {
        let resolver = NativeResolver { _ in MetadataResponse(status:200,body:Data(repeating:32,count:4*1024*1024+1)) }
        do { _ = try await resolver.resolve("https://instagram.com/p/AbC/");XCTFail("Oversized metadata accepted") } catch { XCTAssertTrue(error.localizedDescription.contains("too large")) }
    }
    func testCancelledDownloadCannotBecomeSaved() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = try TransferStore(root:root)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FixtureMediaProtocol.self]
        let transfers = NativeTransfers(store:store,identifier:UUID().uuidString,configuration:config)
        let item = MediaItem(id:"cancel",ordinal:1,kind:"video",url:"https://video.twimg.com/cancel.mp4",width:1920,height:1080)
        let plan = ResolvedPlan(provider:"x",title:"Fixture",requires_selection:false,items:[item])
        let id = try transfers.start(source:"https://x.com/example/status/123",plan:plan,item:item)
        transfers.cancel(id)
        try await Task.sleep(for:.seconds(1))
        XCTAssertEqual(store.get(id)?.state,.cancelled)
    }
    func testPhotosDeniedKeepsValidatedOriginalForExport() async throws {
        guard !MediaSaver.authorized() else { throw XCTSkip("Run this qualification separately with Photos-add access revoked.") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = try TransferStore(root:root)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FixtureMediaProtocol.self]
        let transfers = NativeTransfers(store:store,identifier:UUID().uuidString,configuration:config)
        let item = MediaItem(id:"export",ordinal:1,kind:"video",url:"https://video.twimg.com/export.mp4",width:1920,height:1080)
        let plan = ResolvedPlan(provider:"x",title:"Fixture",requires_selection:false,items:[item])
        let id = try transfers.start(source:"https://x.com/example/status/123",plan:plan,item:item)
        for _ in 0..<80 {
            if let record = store.get(id), record.state == .exportReady {
                let file = try XCTUnwrap(store.fileURL(record)); XCTAssertTrue(FileManager.default.fileExists(atPath:file.path));return
            }
            try await Task.sleep(for:.milliseconds(250))
        }
        XCTFail("The original was not retained for export")
    }
}
