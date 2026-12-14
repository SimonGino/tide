import AppIntents
import Foundation
import TideModels

enum WidgetCurrencyOption: String, AppEnum {
    case usd
    case cny

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        "币种"
    }

    static var caseDisplayRepresentations: [WidgetCurrencyOption: DisplayRepresentation] {
        [
            .usd: "美元 ($)",
            .cny: "人民币 (¥)"
        ]
    }

    var mode: CurrencyMode {
        switch self {
        case .usd: .usd
        case .cny: .cny
        }
    }
}

enum WidgetQuotaDisplayOption: String, AppEnum {
    case remaining
    case used

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        "进度口径"
    }

    static var caseDisplayRepresentations: [WidgetQuotaDisplayOption: DisplayRepresentation] {
        [
            .remaining: "剩余百分比",
            .used: "已用百分比"
        ]
    }

    var mode: QuotaDisplayMode {
        switch self {
        case .remaining: .remaining
        case .used: .used
        }
    }
}

struct TideWidgetConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Tide 小组件" }
    static var description: IntentDescription {
        IntentDescription("自动复用 Tide App 中的配对连接，可自定义币种与进度口径。")
    }

    @Parameter(title: "币种", default: .usd)
    var currency: WidgetCurrencyOption

    @Parameter(title: "进度口径", default: .remaining)
    var displayMode: WidgetQuotaDisplayOption

    init() {
        self.currency = .usd
        self.displayMode = .remaining
    }

    init(
        currency: WidgetCurrencyOption = .usd,
        displayMode: WidgetQuotaDisplayOption = .remaining
    ) {
        self.currency = currency
        self.displayMode = displayMode
    }
}
