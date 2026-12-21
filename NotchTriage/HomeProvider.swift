import Foundation

struct HomeDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let state: String
    let detail: String?
    let symbol: String
    let action: String?
}

@MainActor
protocol HomeProvider: AnyObject {
    func observe(_ update: @escaping ([HomeDevice]) -> Void) async throws
    func perform(_ device: HomeDevice) async throws
    func close()
}

enum HomeError: Error {
    case address, authentication, connection, command, timeout
}

