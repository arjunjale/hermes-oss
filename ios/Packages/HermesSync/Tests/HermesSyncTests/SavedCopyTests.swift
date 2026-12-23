import Foundation
import Testing
import HermesCore
@testable import HermesSync

private func snapshot(_ slug: String = "lisbon-2027", download: Bool = true) -> TripSnapshot {
    var caps = Caps.local
    caps.download = download
    let ticket = Attachment(id: String(repeating: "a", count: 64), name: "ticket.pdf", mime: "application/pdf", size: 4, addedBy: "m1", addedAt: "2026-12-01T00:00:00Z")
    let map = Attachment(id: String(repeating: "b", count: 64), name: "map.png", mime: "image/png", size: 3, addedBy: "m1", addedAt: "2026-12-01T00:00:00Z")
    let state = TripState(
        trip: Trip(id: "srv1", name: "Lisbon", startDate: "2027-05-01", endDate: "2027-05-03", tz: "Europe/Lisbon"),
        members: [Member(id: "m1", name: "Ana", color: "#3b6cf6"), Member(id: "m2", name: "Ben", color: "#d9622b")],
        items: ["i1": Item(id: "i1", kind: .food, title: "Lunch", day: "2027-05-01", startMin: 780, durationMin: 90,
                           orderKey: "0001", status: .planned, createdBy: "m1", attachments: [ticket, map])])
    return TripSnapshot(state: state, me: TripMe(email: "ana@example.com", memberId: "m2", role: "member", can: caps), seq: 4, slug: slug)
}

private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "hermes-tests-\(UUID().uuidString)") }
private func unreachable() -> ServerConfig { ServerConfig(baseURL: URL(string: "http://127.0.0.1:9")!) } // nothing listens there

/// Server trips saved on the phone, with no server to ask.
@Suite @MainActor struct SavedCopyTests {
    @Test func listsAndForgetsTrips() {
        let cache = TripCache(server: unreachable(), root: folder())
        cache.save(snapshot("a-2027"))
        cache.save(snapshot("b-2027"))
        cache.saveQueue([Op(id: "o1", kind: .item, entity: "i1", patch: ["title": "x"], delete: nil)], slug: "a-2027")
        cache.saveMe(MeInfo.stub)
        #expect(cache.slugs() == ["a-2027", "b-2027"])
        cache.remove("a-2027")
        #expect(cache.slugs() == ["b-2027"] && !cache.has("a-2027") && cache.loadQueue(slug: "a-2027").isEmpty)
    }

    @Test func opensAndEditsWithoutTheServer() async throws {
        let cache = TripCache(server: unreachable(), root: folder())
        cache.save(snapshot())
        let api = APIClient(config: unreachable())
        let store = TripStore(api: api, slug: "lisbon-2027", cache: cache)
        await store.start()
        #expect(store.isLoaded && store.conn == .offline)
        store.dispatch(.move(id: "i1", day: "2027-05-02", startMin: 600))
        store.stop()
        // A new launch: the edit is there, still waiting to be sent.
        let again = TripStore(api: api, slug: "lisbon-2027", cache: cache)
        #expect(again.state.items["i1"]?.day == "2027-05-02")
        #expect(!cache.loadQueue(slug: "lisbon-2027").isEmpty)
        // Asking a server that isn't there changes nothing.
        await #expect(throws: APIError.self) { _ = try await cache.update("lisbon-2027", from: api) }
        #expect(cache.load(slug: "lisbon-2027")?.state.items["i1"]?.day == "2027-05-02")
    }

    @Test func aDiscardedTripIsntSavedBack() async throws {
        let cache = TripCache(server: unreachable(), root: folder())
        cache.save(snapshot())
        let store = TripStore(api: APIClient(config: unreachable()), slug: "lisbon-2027", cache: cache)
        store.dispatch(.update(id: "i1") { $0.title = "Late lunch" })
        store.discard()
        cache.remove("lisbon-2027")
        store.stop()
        try await Task.sleep(for: .milliseconds(500)) // past the store's own delayed save
        #expect(!cache.has("lisbon-2027"))
    }

    @Test func becomesATripOfYourOwn() throws {
        let root = folder()
        let cache = TripCache(server: unreachable(), root: root), local = LocalTrips(root: root)
        let snap = snapshot()
        let files = try #require(snap.state.items["i1"]?.attachments)
        try cache.saveFile(Data("%PDF".utf8), for: files[0]) // the map was never downloaded
        let (saved, missing) = local.adopt(snap, from: cache)
        #expect(saved.id != "srv1" && saved.me == "m2" && missing == 1)
        let back = try #require(local.load(saved.id))
        #expect(back.state.items["i1"]?.title == "Lunch" && back.state.items["i1"]?.attachments?.map(\.name) == ["ticket.pdf"])
        cache.clear() // signing out takes the server's copies; this one has its own files
        #expect(try Data(contentsOf: local.fileURL(trip: saved.id, attachment: files[0])) == Data("%PDF".utf8))
        #expect(local.adopt(snap, from: cache).saved.id != saved.id) // twice is two trips
    }

    @Test func filesYouMayNotDownloadStayBehind() throws {
        let root = folder()
        let cache = TripCache(server: unreachable(), root: root), local = LocalTrips(root: root)
        let snap = snapshot(download: false)
        for a in snap.state.items["i1"]?.attachments ?? [] { try cache.saveFile(Data("x".utf8), for: a) }
        let (saved, missing) = local.adopt(snap, from: cache)
        #expect(missing == 2 && saved.state.items["i1"]?.attachments == nil)
    }
}

private extension MeInfo {
    static var stub: MeInfo { try! JSONDecoder().decode(MeInfo.self, from: Data(#"{"email":"ana@example.com"}"#.utf8)) }
}

/// Against a running dev server (see LiveServerTests). Makes and changes a trip of its own.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HERMES_TEST_SERVER"] != nil))
@MainActor
struct SavedCopyServerTests {
    let config = ServerConfig(baseURL: URL(string: ProcessInfo.processInfo.environment["HERMES_TEST_SERVER"] ?? "http://localhost:8100")!)

    @Test func savesATripNobodyOpened() async throws {
        let api = APIClient(config: config), cache = TripCache(server: config, root: folder())
        let slug = try await api.createTrip(name: "Saved \(UInt32.random(in: 0..<999_999))", startDate: "2027-05-01", endDate: "2027-05-03", tz: "Europe/Lisbon", myName: "Ana")
        let pdf = Data("%PDF-1.4 ticket \(slug)".utf8)
        let a = try await api.upload(slug: slug, data: pdf, filename: "ticket.pdf", mime: "application/pdf")
        let put: JSONObject = JSONCoding.object(Item(id: "i1", kind: .food, title: "Lunch", day: "2027-05-01", startMin: 780, durationMin: 90,
                                                     orderKey: "0001", status: .planned, attachments: [a]))
        let results = try await api.sendOps(slug, client: "test", ops: [Op(id: newID("o"), kind: .item, entity: "i1", patch: put.filter { $0.key != "id" && $0.key != "createdBy" }, delete: nil)])
        #expect(results.compactMap(\.error).isEmpty)

        #expect(try await cache.update(slug, from: api))
        await cache.updateFiles(slug, from: api)
        #expect(cache.load(slug: slug)?.state.items["i1"]?.title == "Lunch")
        #expect(try Data(contentsOf: #require(cache.savedFile(a))) == pdf)

        // An edit made offline stays on top of the server's copy, then reaches it.
        cache.saveQueue([Op(id: newID("o"), kind: .item, entity: "i1", patch: ["title": "Long lunch"], delete: nil)], slug: slug)
        #expect(try await cache.update(slug, from: api))
        #expect(cache.load(slug: slug)?.state.items["i1"]?.title == "Long lunch")
        #expect(try await api.tripState(slug).state.items["i1"]?.title == "Lunch")
        await TripStore(api: api, slug: slug, cache: cache).catchUp()
        #expect(try await api.tripState(slug).state.items["i1"]?.title == "Long lunch")
        #expect(cache.loadQueue(slug: slug).isEmpty)
    }

    @Test func noticesATripThatIsGone() async throws {
        let api = APIClient(config: config), cache = TripCache(server: config, root: folder())
        cache.save(snapshot("never-was-2027"))
        #expect(try await cache.update("never-was-2027", from: api) == false)
        #expect(cache.has("never-was-2027")) // telling is all it does
    }
}
