import Foundation

enum JevHTTPError: Error {
  case unauthorized, insufficientBalance, rateLimited, network, invalidResponse, unavailable
}

final class JevHTTPClient {
  private let session: URLSession
  private let endpoint = URL(string: "https://api.typesafe.ai/v1/systemone")!

  init(session: URLSession = URLSession(configuration: .ephemeral)) {
    self.session = session
  }

  func evaluate(payload: [String: Any], key: String,
                completion: @escaping (Result<[String: Any], JevHTTPError>) -> Void) {
    guard !key.isEmpty, JSONSerialization.isValidJSONObject(payload),
          let body = try? JSONSerialization.data(withJSONObject: payload) else {
      completion(.failure(.invalidResponse)); return
    }
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.timeoutInterval = 20
    request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    session.dataTask(with: request) { data, response, error in
      guard error == nil, let http = response as? HTTPURLResponse else {
        completion(.failure(.network)); return
      }
      switch http.statusCode {
      case 401, 403: completion(.failure(.unauthorized))
      case 402: completion(.failure(.insufficientBalance))
      case 429: completion(.failure(.rateLimited))
      case 200:
        guard let data, let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
          completion(.failure(.invalidResponse)); return
        }
        completion(.success(body))
      default: completion(.failure(.unavailable))
      }
    }.resume()
  }
}
