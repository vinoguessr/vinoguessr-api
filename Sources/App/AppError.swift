import Garuda

struct AppError: ResponseError, Sendable {
  let status: HTTPStatus
  let code: String
  let message: String?

  init(status: HTTPStatus, code: String, message: String? = nil) {
    self.status = status
    self.code = code
    self.message = message
  }

  var reason: String? { code }
}
