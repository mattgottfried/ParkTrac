import Foundation

enum ParkAPIError: LocalizedError {
    case badResponse(Int)
    case decodingFailed(Error)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "Server returned status \(code)"
        case .decodingFailed(let err): return "Failed to decode response: \(err.localizedDescription)"
        }
    }
}

actor ParkAPIService {
    static let shared = ParkAPIService()
    private let base = URL(string: "https://api.themeparks.wiki/v1")!
    private let decoder = JSONDecoder()

    /// Parks whose latest live data came with Parky's faster waits (the UI shows its credit link)
    private(set) var parkyParkIds: Set<String> = []

    private struct FastLiveResponse: Decodable {
        let liveData: [LiveDataEntry]
        let parkyRides: Int?
    }

    /// Live waits: first from the ThrillTrack alerts server's `/v1/live` (themeparks.wiki with
    /// Parky's faster waits merged in for the 10 US parks it covers — same entries and ride ids),
    /// else straight from themeparks.wiki.
    func fetchLiveData(for parkId: String) async throws -> [LiveDataEntry] {
        if let fast = await fetchFastLive(parkId) { return fast }
        try Task.checkCancellation()   // a cancelled background refresh mustn't start the next request
        parkyParkIds.remove(parkId)
        let url = base.appendingPathComponent("entity/\(parkId)/live")
        let data = try await get(url)
        do {
            return try decoder.decode(LiveDataResponse.self, from: data).liveData
        } catch {
            throw ParkAPIError.decodingFailed(error)
        }
    }

    func fetchParks(for group: ParkGroup) async throws -> [ParkEntity] {
        try await fetchDestinationChildren(destinationId: group.destinationId)
    }

    func fetchDestinationChildren(destinationId: String) async throws -> [ParkEntity] {
        let url = base.appendingPathComponent("entity/\(destinationId)/children")
        let data = try await get(url)
        do {
            let response = try decoder.decode(DestinationChildrenResponse.self, from: data)
            return response.children.filter { $0.entityType == "PARK" }
        } catch {
            throw ParkAPIError.decodingFailed(error)
        }
    }

    func fetchAttractionChildren(parkId: String) async throws -> [AttractionEntity] {
        let url = base.appendingPathComponent("entity/\(parkId)/children")
        let data = try await get(url)
        do {
            let response = try decoder.decode(ParkChildrenResponse.self, from: data)
            return response.children.filter { $0.entityType == "ATTRACTION" }
        } catch {
            throw ParkAPIError.decodingFailed(error)
        }
    }

    func fetchSchedule(parkId: String) async throws -> [ParkScheduleDay] {
        let url = base.appendingPathComponent("entity/\(parkId)/schedule")
        let data = try await get(url)
        do {
            return try decoder.decode(ScheduleResponse.self, from: data).schedule
        } catch {
            throw ParkAPIError.decodingFailed(error)
        }
    }

    /// After the alerts server fails (e.g. a Wi-Fi network that blocks it), go straight to
    /// themeparks.wiki for a couple of minutes instead of waiting on the server every refresh.
    private var fastLiveSkipUntil: Date?

    private func fetchFastLive(_ parkId: String) async -> [LiveDataEntry]? {
        if let until = fastLiveSkipUntil, until > .now { return nil }
        guard let live = await requestFastLive(parkId) else {
            if Task.isCancelled { return nil }   // says nothing about the server
            fastLiveSkipUntil = Date.now.addingTimeInterval(120)
            return nil
        }
        fastLiveSkipUntil = nil
        return live
    }

    private func requestFastLive(_ parkId: String) async -> [LiveDataEntry]? {
        let server = (UserDefaults.standard.string(forKey: "instantAlertsServerURL") ?? InstantAlertsService.defaultServerURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty, var comps = URLComponents(string: server) else { return nil }
        comps.path = (comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path) + "/v1/live"
        comps.queryItems = [URLQueryItem(name: "parkId", value: parkId)]
        guard let url = comps.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let body = try? decoder.decode(FastLiveResponse.self, from: data) else { return nil }
        if (body.parkyRides ?? 0) > 0 { parkyParkIds.insert(parkId) } else { parkyParkIds.remove(parkId) }
        return body.liveData
    }

    private func get(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw ParkAPIError.badResponse(code)
        }
        return data
    }
}
