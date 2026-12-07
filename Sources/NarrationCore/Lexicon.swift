import Foundation

public enum DictionaryKind: String, CaseIterable, Identifiable, Sendable {
    case abbreviations = "Сокращения"
    case slang = "Сленг"
    case stress = "Ударения и произношение"
    case intonation = "Интонации"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .abbreviations: studioText(rawValue, "Abbreviations")
        case .slang: studioText(rawValue, "Slang")
        case .stress: studioText(rawValue, "Stress & Pronunciation")
        case .intonation: studioText(rawValue, "Intonation")
        }
    }
}

public struct GlossarySettings: Sendable {
    public var abbreviations: Bool
    public var slang: Bool
    public var stress: Bool
    public init(abbreviations: Bool = true, slang: Bool = true, stress: Bool = true) {
        self.abbreviations=abbreviations; self.slang=slang; self.stress=stress
    }
    func enabled(_ kind: DictionaryKind) -> Bool {
        switch kind {
        case .abbreviations: abbreviations
        case .slang: slang
        case .stress: stress
        case .intonation: false
        }
    }
}

public struct LexiconEntry: Identifiable, Sendable {
    public let kind: DictionaryKind
    public let written: String
    public let spoken: String
    let insensitive: Bool
    public var id: String { kind.rawValue + "|" + written }
    init(_ kind: DictionaryKind,_ written: String,_ spoken:String,caseless: Bool=false) {
        self.kind=kind; self.written=written; self.spoken=spoken; self.insensitive=caseless
    }
}

public enum Lexicon {
    private static let english: [LexiconEntry] = [
        .init(.abbreviations,"AI","A I"), .init(.abbreviations,"API","A P I"),
        .init(.abbreviations,"CPU","C P U"), .init(.abbreviations,"GPU","G P U"),
        .init(.abbreviations,"FFT","F F T"), .init(.abbreviations,"FPS","frames per second"),
        .init(.abbreviations,"HUD","heads-up display"), .init(.abbreviations,"UI","U I"),
        .init(.abbreviations,"UX","U X"), .init(.abbreviations,"ASMR","A S M R"),
        .init(.abbreviations,"4K","four K"), .init(.abbreviations,"3D","three D"),
        .init(.abbreviations,"RTF","real-time factor"), .init(.abbreviations,"WAV","wave"),
        .init(.abbreviations,"MP4","M P four"), .init(.abbreviations,"YouTube","YouTube"),
        .init(.abbreviations,"e.g.","for example"), .init(.abbreviations,"i.e.","that is"),
        .init(.abbreviations,"etc.","and so on"),
        .init(.slang,"idk","I don't know",caseless:true), .init(.slang,"tbh","to be honest",caseless:true),
        .init(.slang,"btw","by the way",caseless:true), .init(.slang,"fyi","for your information",caseless:true),
        .init(.slang,"imo","in my opinion",caseless:true), .init(.slang,"brb","be right back",caseless:true),
        .init(.slang,"afk","away from keyboard",caseless:true), .init(.slang,"DM","direct message"),
        .init(.slang,"irl","in real life",caseless:true), .init(.slang,"jk","just kidding",caseless:true),
    ]
    private static let russian: [LexiconEntry] = [
        .init(.abbreviations,"ИИ","искусственный интеллект"), .init(.abbreviations,"ВПП","взлётно-посадочная полоса"),
        .init(.abbreviations,"ОЗУ","оперативная память"), .init(.abbreviations,"ТЗ","техническое задание"),
        .init(.abbreviations,"ПО","программное обеспечение"), .init(.abbreviations,"SDK","эс ди кей"),
        .init(.abbreviations,"API","эй пи ай"), .init(.abbreviations,"CPU","си пи ю"),
        .init(.abbreviations,"GPU","джи пи ю"), .init(.abbreviations,"FPS","кадров в секунду"),
        .init(.abbreviations,"UI","ю ай"), .init(.abbreviations,"UX","ю икс"),
        .init(.abbreviations,"FFT","эф эф ти"), .init(.abbreviations,"WAV","вэйв"),
        .init(.abbreviations,"4K","четыре ка"), .init(.abbreviations,"3D","три дэ"),
        .init(.abbreviations,"OBS","оу би эс"), .init(.abbreviations,"МЧС","эм че эс"),
        .init(.abbreviations,"и т. д.","и так далее"), .init(.abbreviations,"и т.д.","и так далее"),
        .init(.abbreviations,"и т. п.","и тому подобное"), .init(.abbreviations,"т. е.","то есть"),
        .init(.slang,"пж","пожалуйста",caseless:true), .init(.slang,"спс","спасибо",caseless:true),
        .init(.slang,"имхо","по моему мнению",caseless:true), .init(.slang,"хз","не знаю",caseless:true),
        .init(.slang,"щас","сейчас",caseless:true), .init(.slang,"мб","может быть",caseless:true),
        .init(.slang,"рофл","рофл",caseless:true), .init(.slang,"лол","лол",caseless:true),
        .init(.stress,"звонит","звони́т",caseless:true), .init(.stress,"каталог","катало́г",caseless:true),
        .init(.stress,"квартал","кварта́л",caseless:true), .init(.stress,"договор","догово́р",caseless:true),
        .init(.stress,"торты","то́рты",caseless:true), .init(.stress,"заём","заём",caseless:true),
        .init(.stress,"съёмка","съёмка",caseless:true), .init(.stress,"самолет","самолёт",caseless:true),
        .init(.stress,"полет","полёт",caseless:true), .init(.stress,"взлет","взлёт",caseless:true),
        .init(.stress,"пилотаж","пилота́ж",caseless:true), .init(.stress,"шасси","шасси́",caseless:true),
        .init(.stress,"аэродром","аэродро́м",caseless:true), .init(.stress,"форсаж","форса́ж",caseless:true),
        .init(.stress,"обеспечение","обеспе́чение",caseless:true), .init(.stress,"диспансер","диспансе́р",caseless:true),
    ]
    private static let ruTech: [LexiconEntry] = [
        .init(.stress,"Airflow","э́рфлоу",caseless:true), .init(.stress,"Godot","годо́",caseless:true),
        .init(.stress,"Rust","раст"), .init(.stress,"YouTube","ютуб",caseless:true),
        .init(.stress,"Hugging Face","ха́ггинг фэйс",caseless:true), .init(.stress,"Qwen","квэн",caseless:true),
    ]
    private static let enTech: [LexiconEntry] = [
        .init(.stress,"Godot","guh-DOH",caseless:true), .init(.stress,"Airflow","air flow",caseless:true),
        .init(.stress,"Qwen","kwen",caseless:true), .init(.stress,"GUI","gooey"),
        .init(.stress,"SQL","S Q L"),
    ]

    public static let kokoroIPA: [String:String] = [
        "godot":"ɡəˈdoʊ", "airflow":"ˈɛɹfloʊ", "qwen":"kwɛn", "GUI":"ˈɡui"
    ]

    public static func entries(for model: SpeechModel, language: Language) -> [LexiconEntry] {
        let cues: [LexiconEntry] = [
            .init(.intonation,studioText("спокойно", "calm"), model == .kokoro ? studioText("Мягче, медленнее; удлиняются паузы на запятых.", "Softer and slower, with longer pauses at commas.") : studioText("Медленнее, тише и с более длинными паузами между фрагментами.", "Slower and quieter, with longer pauses between passages.")),
            .init(.intonation,studioText("энергично", "energetic"),studioText("Быстрее; короткие паузы и немного выше уровень.", "Faster, with shorter pauses and slightly higher level.")),
            .init(.intonation,studioText("акцент", "emphasis"),studioText("Небольшое замедление и усиление блока.", "Slightly slower and more emphatic.")),
            .init(.intonation,studioText("вопросительно", "question"),studioText("Завершает фразу вопросительным знаком перед синтезом.", "Ends the phrase with a question mark before synthesis.")),
            .init(.intonation,"[pause: 700]",studioText("Точные 700 мс тишины, независимо от модели.", "Exactly 700 ms of silence, regardless of model."))
        ]
        if language == .russian { return russian + ruTech + cues }
        if model == .kokoro {
            return english + enTech.map { entry in
                let ipa = kokoroIPA[entry.written] ?? kokoroIPA[entry.written.lowercased()]
                return .init(entry.kind,entry.written,ipa ?? entry.spoken,caseless:entry.insensitive)
            } + cues
        }
        return english + enTech + cues
    }

    public static func apply(_ original:String, model:SpeechModel, language:Language,
                             settings:GlossarySettings) -> String {
        let rules = entries(for:model,language:language).filter {
            let phonetic = model == .kokoro && $0.kind == .stress &&
               (kokoroIPA[$0.written] != nil || kokoroIPA[$0.written.lowercased()] != nil)
            return settings.enabled($0.kind) && $0.written != $0.spoken && !phonetic
        }.sorted { $0.written.count > $1.written.count }

        // Do not turn URL/addresses into a different address or unexpectedly say an acronym inside one.
        let protected = try! NSRegularExpression(pattern:#"(?:https?://|www\.)\S+|[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}"#,
                                                  options:[.caseInsensitive])
        var result = "", start = original.startIndex
        for match in protected.matches(in:original,range:NSRange(original.startIndex...,in:original)) {
            guard let span = Range(match.range,in:original) else { continue }
            result += replace(String(original[start..<span.lowerBound]),rules:rules)
            result += original[span]
            start = span.upperBound
        }
        return result + replace(String(original[start...]),rules:rules)
    }
    private static func replace(_ text:String,rules:[LexiconEntry]) -> String {
        var out = text
        for rule in rules {
            let key = NSRegularExpression.escapedPattern(for:rule.written)
            let re = try! NSRegularExpression(pattern:#"(?<![\p{L}\p{M}\p{N}_])"# + key + #"(?![\p{L}\p{M}\p{N}_])"#,
                                               options:rule.insensitive ? [.caseInsensitive] : [])
            out = re.stringByReplacingMatches(in:out,range:NSRange(out.startIndex...,in:out),
                  withTemplate:NSRegularExpression.escapedTemplate(for:rule.spoken))
        }
        return out
    }
}
