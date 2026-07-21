import Foundation

// Optional cross-device sync for bulb/vacuum *settings* (names, colors, brightness,
// Quick Actions, known-bulb list, vacuum IP/name/model) via a JSON file the user keeps
// in their own Google Drive, shared as "anyone with the link — viewer". No Google
// account/OAuth is wired into the app (that's a lot of machinery for what this needs) —
// instead we just GET Drive's public direct-download URL, which works with zero auth
// as long as the file is link-shared. Writing back is manual: the app builds the JSON
// and puts it on the clipboard, the user pastes it into the Drive file themselves.
//
// Deliberately excludes anything that isn't a "setting": no live on/off state, no
// battery/cleaning status, and — most importantly — no vacuum token (VacuumDevice's
// own Codable conformance already keeps the token out of anything that isn't the
// Keychain, and SyncVacuumEntry below has no token field at all, so there's nothing to
// leak even if the Drive link ends up shared more widely than intended).

struct SyncPayload: Codable {
    var bulbs: BulbSyncSection?
    var vacuum: VacuumSyncSection?
}

struct BulbSyncSection: Codable {
    var knownBulbs: [SyncKnownBulb]
    var names: [String: String]
    var colors: [String: String]
    var brightness: [String: Int]
    var quickActions: [QuickAction]
}

struct SyncKnownBulb: Codable {
    var ip: String
    var kind: BulbKind
}

struct VacuumSyncSection: Codable {
    var vacuums: [SyncVacuumEntry]
}

struct SyncVacuumEntry: Codable {
    var ip: String
    var name: String
    var model: String
}

enum DriveSyncError: Error {
    case noFileID
    case badResponse
}

enum DriveSyncService {
    private static let fileIDKey = "driveSyncFileID"

    static var fileID: String? {
        get { UserDefaults.standard.string(forKey: fileIDKey) }
        set { UserDefaults.standard.set(newValue, forKey: fileIDKey) }
    }

    // Accepts a raw file ID, a ".../file/d/<id>/view" share link, or a
    // "...?id=<id>&..." link — whatever the user pastes from Drive's share sheet.
    static func parseFileID(from input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: "/d/") {
            let after = trimmed[range.upperBound...]
            if let slash = after.firstIndex(of: "/") {
                return String(after[..<slash])
            }
            return String(after)
        }
        if let range = trimmed.range(of: "id=") {
            let after = trimmed[range.upperBound...]
            if let amp = after.firstIndex(of: "&") {
                return String(after[..<amp])
            }
            return String(after)
        }
        return trimmed
    }

    static func download(completion: @escaping (Result<SyncPayload, Error>) -> Void) {
        guard let fileID, !fileID.isEmpty else {
            completion(.failure(DriveSyncError.noFileID))
            return
        }
        guard let url = URL(string: "https://drive.google.com/uc?export=download&id=\(fileID)") else {
            completion(.failure(DriveSyncError.badResponse))
            return
        }

        URLSession.shared.dataTask(with: url) { data, response, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let data else {
                completion(.failure(DriveSyncError.badResponse))
                return
            }
            do {
                let payload = try JSONDecoder().decode(SyncPayload.self, from: data)
                completion(.success(payload))
            } catch {
                completion(.failure(error))
            }
        }.resume()
    }
}
