import Foundation
import Garuda

enum AuthenticatedUserKey: RequestContextKey { typealias Value = Foundation.UUID }
