import Foundation

/// One control of an effect, with the same rounding and limits as the Windows and macOS apps.
struct Dial: Hashable {
    let name: String, unit: String
    let min: Double, max: Double, defaultValue: Double, step: Double
    let log: Bool

    func limit(_ v: Double) -> Double { Swift.min(max, Swift.max(min, v)) }
    func snap(_ v: Double) -> Double { limit((v / step).rounded() * step) }
    func normal(_ v: Double) -> Double {
        log ? Foundation.log(v / min) / Foundation.log(max / min) : (v - min) / (max - min)
    }
    func actual(_ ratio: Double) -> Double {
        let r = Swift.min(1, Swift.max(0, ratio))
        return log ? min * pow(max / min, r) : min + r * (max - min)
    }
    func number(_ v: Double) -> String {
        let digits = step < 0.1 ? 2 : step < 1 ? 1 : 0
        return String(format: "%.\(digits)f", v).replacingOccurrences(of: "-", with: "−")
    }
}

struct EffectType {
    let kind: Int
    let name: String, group: String, color: String, icon: String, about: String
    let dials: [Dial]
}

struct FactoryTone {
    let bank: String, name: String, hint: String
    let master: Double
    let pedals: [(kind: Int, values: [Double])]
}

/// Effects and factory tones from shared/catalog.xml, the file the Windows and macOS apps use too.
final class Catalog {
    static let shared = Catalog()
    let effects: [EffectType]
    let menuOrder: [Int]
    let banks: [String]
    let tones: [FactoryTone]

    private init() {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "xml"), let data = try? Data(contentsOf: url),
              let root = XMLItem.parse(data), root.name == "catalog", root["version"] == "1" else {
            fatalError("The effect catalogue (shared/catalog.xml) is missing.")
        }
        func attr(_ e: XMLItem, _ n: String) -> String { e[n] ?? "" }
        func num(_ e: XMLItem, _ n: String) -> Double { Double(attr(e, n)) ?? 0 }
        func numbers(_ s: String) -> [Double] { s.split(separator: " ").compactMap { Double($0) } }
        effects = (root.first("effects")?.elements("effect") ?? []).enumerated().map { index, e in
            EffectType(kind: index, name: attr(e, "name"), group: attr(e, "group"), color: attr(e, "color"), icon: attr(e, "icon"),
                       about: e.first("about")?.text ?? "",
                       dials: e.elements("dial").map { d in
                           Dial(name: attr(d, "name"), unit: attr(d, "unit"), min: num(d, "min"), max: num(d, "max"),
                                defaultValue: num(d, "default"), step: num(d, "step"), log: attr(d, "log") == "true")
                       })
        }
        menuOrder = numbers(root.first("menu").map { attr($0, "order") } ?? "").map { Int($0) }
        banks = (root.first("banks")?.elements("bank") ?? []).map { attr($0, "name") }
        tones = (root.first("tones")?.elements("tone") ?? []).map { t in
            FactoryTone(bank: attr(t, "bank"), name: attr(t, "name"), hint: t.first("hint")?.text ?? "",
                        master: num(t, "master"),
                        pedals: t.elements("pedal").map { (Int(attr($0, "kind")) ?? 0, numbers(attr($0, "values"))) })
        }
    }

    func tones(in bank: String) -> [Int] { tones.indices.filter { tones[$0].bank == bank } }
}
