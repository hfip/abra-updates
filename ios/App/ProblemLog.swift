import Combine
import Foundation

/// سجل مشاكل قابل للنسخ من الإعدادات. منقّح دائماً: الهوست
/// فقط، بلا كلمات مرور ولا توكنات ولا روابط كاملة، لأن روابط
/// البث تحمل بيانات الاشتراك داخلها. آمن للاستدعاء من أي
/// سياق (شبكة/محركات/واجهة) بقفل داخلي، والنشر على الرئيسي.
final class ProblemLog: ObservableObject, @unchecked Sendable {
    static let shared = ProblemLog()

    @Published private(set) var entries: [String] = []
    private var storage: [String] = []
    private let lock = NSLock()
    private let cap = 200
    private let formatter: DateFormatter

    private init() {
        formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
    }

    func log(_ area: String, _ message: String) {
        let line = "[\(formatter.string(from: Date()))] \(area): \(message)"
        lock.lock()
        storage.append(line)
        if storage.count > cap {
            storage.removeFirst(storage.count - cap)
        }
        let snapshot = storage
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.entries = snapshot
        }
    }

    /// تسجيل فشل رابط بهوست فقط.
    func logURLFailure(_ area: String, url: URL?, error: Error) {
        let host = url?.host ?? "غير معروف"
        let nsError = error as NSError
        log(area, "فشل الاتصال بـ \(host) (\(nsError.domain) \(nsError.code))")
    }

    func clear() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.entries = []
        }
    }

    var copyText: String {
        lock.lock()
        defer { lock.unlock() }
        if storage.isEmpty { return "لا توجد أحداث مسجلة." }
        return storage.joined(separator: "\n")
    }
}
