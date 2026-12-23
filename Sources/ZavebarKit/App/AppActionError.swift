import Foundation

enum AppActionError: LocalizedError {
    case invalidRequest
    case missingRecord

    var errorDescription: String? {
        switch self {
        case .invalidRequest: uiText("操作参数无效。", "Invalid action parameters.")
        case .missingRecord: uiText("找不到对应的记录。", "Record not found.")
        }
    }
}
