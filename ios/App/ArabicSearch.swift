import Foundation

/// بحث متسامح مع العربية: يوحّد ة/ه وى/ي والهمزات ويزيل
/// التشكيل والتطويل، حتى يجد «قناة» عند كتابة «قناه».
/// التطبيع يُحسب مرة عند تحميل الكتالوج ويُحفظ مع العنصر،
/// فلا نعيد تطبيع آلاف الأسماء مع كل حرف يكتبه المستخدم.
enum ArabicSearch {
    static func normalize(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x064B...0x0652, 0x0670, 0x0640:
                continue // تشكيل وتطويل
            case 0x0629: // ة
                result.append("ه")
            case 0x0649: // ى
                result.append("ي")
            case 0x0623, 0x0625, 0x0622, 0x0671: // أ إ آ ٱ
                result.append("ا")
            case 0x0624: // ؤ
                result.append("و")
            case 0x0626: // ئ
                result.append("ي")
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// كل كلمات الاستعلام يجب أن تظهر في الاسم المطبّع.
    static func matches(normalizedName: String, normalizedQuery: String) -> Bool {
        if normalizedQuery.isEmpty { return true }
        for word in normalizedQuery.split(separator: " ") {
            if !normalizedName.contains(String(word)) { return false }
        }
        return true
    }
}
