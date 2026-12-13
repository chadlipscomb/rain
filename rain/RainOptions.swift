//
//  RainOptions.swift
//  rain
//
//  User options (stored with ScreenSaverDefaults) and the Options sheet.
//
//  Strings are translated in code rather than in a string catalog: the saver
//  runs inside Apple's legacyScreenSaver host, and a built-in table is the most
//  dependable way to follow the user's language there.
//

import AppKit
import ScreenSaver
import UniformTypeIdentifiers
import notify
import os

/// Option keys are shared with the cross-process notification handler in `RainView`.
enum RainOptionKey {
    static let showClock = "ShowClock"
    static let scene = "Scene"
    static let heavyRain = "HeavyRain"
    static let differentViews = "DifferentViews"
    static let powerSaving = "PowerSaving"
    static let stillCamera = "StillCamera"
    /// Path of the picture for the Custom Image scene (a copy in the host's container).
    static let customImage = "CustomImage"
    /// The chosen picture's original file name, for the Options sheet.
    static let customImageName = "CustomImageName"
    /// How much the picture behind the glass is dimmed (0 … 0.9).
    static let backdropDim = "BackdropDim"
    /// 0 follows the real clock, 1 day, 2 night.
    static let timeOfDay = "TimeOfDay"
}

/// System Settings may host the options sheet in a different `legacyScreenSaver`
/// process from the preview. Preferences written by one process are cached by the
/// other, and sandboxed apps cannot post distributed notifications, so changes are
/// announced with Darwin notifications and the receiver reloads the preferences.
enum RainOptionNotification {
    static let prefix = "com.chadlipscomb.Rainscreen.options."
    static let keys = [RainOptionKey.showClock, RainOptionKey.scene, RainOptionKey.heavyRain,
                       RainOptionKey.differentViews, RainOptionKey.powerSaving, RainOptionKey.stillCamera,
                       RainOptionKey.customImage, RainOptionKey.backdropDim, RainOptionKey.timeOfDay]
    static func name(for key: String) -> String { prefix + key }
}

enum RainOptions {
    private static let showClockKey = RainOptionKey.showClock
    private static let sceneKey = RainOptionKey.scene
    private static let heavyRainKey = RainOptionKey.heavyRain
    private static let differentViewsKey = RainOptionKey.differentViews
    private static let powerSavingKey = RainOptionKey.powerSaving
    private static let stillCameraKey = RainOptionKey.stillCamera

    private static var defaults: ScreenSaverDefaults? {
        let id = Bundle(for: RainView.self).bundleIdentifier ?? "Rainscreen"
        let d = ScreenSaverDefaults(forModuleWithName: id)
        d?.register(defaults: [showClockKey: false, sceneKey: RainScene.screen.rawValue, heavyRainKey: false,
                                differentViewsKey: false, powerSavingKey: true, stillCameraKey: false,
                                RainOptionKey.backdropDim: defaultBackdropDim])
        return d
    }

    /// Drops this process's cached copy of the preferences and reloads them from
    /// disk. `ScreenSaverDefaults` otherwise keeps the values it first read, even
    /// after the options sheet in another process has written new ones.
    static func refresh() {
        _ = defaults?.synchronize()
        importShared()
    }

    private static func broadcast(_ key: String) {
        exportShared(key)
        notify_post(RainOptionNotification.name(for: key))
    }

    // MARK: Options shared by the menu bar app

    /// Set by Rainscreen Wallpaper: every change it makes is also written to a small file
    /// that the screen saver picks up, so the menu bar app's Options control both. The
    /// screen saver host is sandboxed with its own preferences, which the app cannot
    /// write; but the host may read files anywhere, so the hand-over is a file in the
    /// real home folder. The newest change wins: options set in System Settings afterwards
    /// stay until the app changes something again.
    static var sharesWithScreenSaver = false

    private static let sharedStampSuffix = ".SharedStamp"
    private static let sharedKeys = [RainOptionKey.showClock, RainOptionKey.scene, RainOptionKey.heavyRain,
                                     RainOptionKey.differentViews, RainOptionKey.powerSaving, RainOptionKey.stillCamera,
                                     RainOptionKey.customImage, RainOptionKey.customImageName,
                                     RainOptionKey.backdropDim, RainOptionKey.timeOfDay]

    /// The real home folder: inside the sandbox `NSHomeDirectory()` is the container.
    private static var sharedFile: URL? {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: dir))
            .appendingPathComponent("Library/Application Support/Rainscreen/shared-options.plist")
    }

    /// Notes one changed option in the shared file, with the time of the change (the menu
    /// bar app only). Options the app never touched are not in the file, so they stay as
    /// they were set in System Settings.
    static func exportShared(_ key: String) {
        guard sharesWithScreenSaver, let d = defaults, let file = sharedFile else { return }
        var out = (NSDictionary(contentsOf: file) as? [String: Any]) ?? [:]
        let keys = key == RainOptionKey.customImage ? [key, RainOptionKey.customImageName] : [key]
        for k in keys {
            guard let v = d.object(forKey: k) else { continue }
            out[k] = v
            out[k + sharedStampSuffix] = Date().timeIntervalSince1970
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        (out as NSDictionary).write(to: file, atomically: true)
    }

    /// Takes over each shared option that changed after the last time it was taken (the screen saver only).
    private static func importShared() {
        guard !sharesWithScreenSaver, let d = defaults, let file = sharedFile,
              let shared = NSDictionary(contentsOf: file) as? [String: Any] else { return }
        var took = false
        for key in sharedKeys {
            guard let v = shared[key], let stamp = shared[key + sharedStampSuffix] as? Double,
                  stamp > d.double(forKey: key + sharedStampSuffix) else { continue }
            d.set(v, forKey: key)
            d.set(stamp, forKey: key + sharedStampSuffix)
            took = true
        }
        if took {
            d.synchronize()
            rainLog.info("took over options shared by Rainscreen Wallpaper")
        }
    }

    static var showClock: Bool {
        get { defaults?.bool(forKey: showClockKey) ?? false }
        set {
            guard let d = defaults else { return }
            d.set(newValue, forKey: showClockKey)
            d.synchronize()
            broadcast(showClockKey)
        }
    }

    static var heavyRain: Bool {
        get { defaults?.bool(forKey: heavyRainKey) ?? false }
        set {
            guard let d = defaults else { return }
            d.set(newValue, forKey: heavyRainKey)
            d.synchronize()
            broadcast(heavyRainKey)
        }
    }

    /// Each display builds its own random take on the scene (off: all displays show the same one).
    static var differentViews: Bool {
        get { defaults?.bool(forKey: differentViewsKey) ?? false }
        set {
            guard let d = defaults else { return }
            d.set(newValue, forKey: differentViewsKey)
            d.synchronize()
            broadcast(differentViewsKey)
        }
    }

    /// On battery or in Low Power Mode: 30 fps and 75 % resolution (see PowerState). On by default.
    static var powerSaving: Bool {
        get { defaults?.bool(forKey: powerSavingKey) ?? true }
        set {
            guard let d = defaults else { return }
            d.set(newValue, forKey: powerSavingKey)
            d.synchronize()
            broadcast(powerSavingKey)
        }
    }

    /// No camera drift: the street, the lights and the pane stay put (off by default).
    static var stillCamera: Bool {
        get { defaults?.bool(forKey: stillCameraKey) ?? false }
        set {
            guard let d = defaults else { return }
            d.set(newValue, forKey: stillCameraKey)
            d.synchronize()
            broadcast(stillCameraKey)
        }
    }

    /// A lit desktop is much brighter than a street at night, so it starts a little dimmed.
    static let defaultBackdropDim = 0.25
    static let maxBackdropDim = 0.9

    /// How much the Last Screen / Custom Image picture is dimmed: 0 (as it is) … 0.9.
    static var backdropDim: Double {
        get { min(max(defaults?.double(forKey: RainOptionKey.backdropDim) ?? defaultBackdropDim, 0), maxBackdropDim) }
        set {
            guard let d = defaults else { return }
            d.set(min(max(newValue, 0), maxBackdropDim), forKey: RainOptionKey.backdropDim)
            d.synchronize()
            broadcast(RainOptionKey.backdropDim)
        }
    }

    /// The light behind the glass: Auto (0, the default) follows the real clock.
    static var timeOfDay: RainTimeOfDay {
        get { RainTimeOfDay(rawValue: defaults?.integer(forKey: RainOptionKey.timeOfDay) ?? 0) ?? .auto }
        set {
            guard let d = defaults else { return }
            d.set(newValue.rawValue, forKey: RainOptionKey.timeOfDay)
            d.synchronize()
            broadcast(RainOptionKey.timeOfDay)
        }
    }

    /// The picture for the Custom Image scene, if one was chosen and is still there.
    static var customImage: URL? {
        guard let path = defaults?.string(forKey: RainOptionKey.customImage), !path.isEmpty,
              FileManager.default.isReadableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// The chosen picture's own file name (the stored copy is renamed).
    static var customImageName: String? {
        guard customImage != nil else { return nil }
        return defaults?.string(forKey: RainOptionKey.customImageName)
    }

    /// Takes a picture the user picked: copies it into the host's container and remembers it.
    static func setCustomImage(_ source: URL) {
        guard let d = defaults else { return }
        let stored = ScreenBackground.adopt(source)
        d.set(stored.path, forKey: RainOptionKey.customImage)
        d.set(source.lastPathComponent, forKey: RainOptionKey.customImageName)
        d.synchronize()
        broadcast(RainOptionKey.customImage)
    }

    static var scene: RainScene {
        get { RainScene(rawValue: defaults?.string(forKey: sceneKey) ?? "") ?? .screen }
        set {
            guard let d = defaults else { return }
            d.set(newValue.rawValue, forKey: sceneKey)
            d.synchronize()
            broadcast(sceneKey)
        }
    }
}

// MARK: - Localisation

enum RainStrings {
    /// [language: (show clock, done, scene, heavy rain, different view on each display, save energy on battery, still camera)] — every language macOS can be set to.
    private static let table: [String: (String, String, String, String, String, String, String)] = [
        "en": ("Show clock", "Done", "Scene", "Heavy rain", "Different view on each display", "Save energy on battery", "Still camera"),
        "ar": ("إظهار الساعة", "تم", "المشهد", "مطر غزير", "منظر مختلف على كل شاشة", "توفير الطاقة عند العمل بالبطارية", "كاميرا ثابتة"),
        "bg": ("Показвай часовник", "Готово", "Сцена", "Силен дъжд", "Различен изглед на всеки екран", "Пести енергия на батерия", "Неподвижна камера"),
        "bn": ("ঘড়ি দেখান", "সম্পন্ন", "দৃশ্য", "ভারী বৃষ্টি", "প্রতিটি ডিসপ্লেতে আলাদা দৃশ্য", "ব্যাটারিতে শক্তি সাশ্রয়", "স্থির ক্যামেরা"),
        "ca": ("Mostra el rellotge", "Fet", "Escena", "Pluja intensa", "Vista diferent a cada pantalla", "Estalvia energia amb bateria", "Càmera fixa"),
        "cs": ("Zobrazovat hodiny", "Hotovo", "Scéna", "Silný déšť", "Jiný pohled na každém displeji", "Šetřit energii na baterii", "Nehybná kamera"),
        "da": ("Vis ur", "Færdig", "Scene", "Kraftig regn", "Forskellig visning på hver skærm", "Spar energi på batteri", "Stillestående kamera"),
        "de": ("Uhr anzeigen", "Fertig", "Szene", "Starker Regen", "Unterschiedliche Ansicht auf jedem Display", "Energie sparen im Akkubetrieb", "Feststehende Kamera"),
        "el": ("Εμφάνιση ρολογιού", "Τέλος", "Σκηνή", "Έντονη βροχή", "Διαφορετική όψη σε κάθε οθόνη", "Εξοικονόμηση ενέργειας με μπαταρία", "Σταθερή κάμερα"),
        "es": ("Mostrar reloj", "OK", "Escena", "Lluvia intensa", "Vista distinta en cada pantalla", "Ahorrar energía con batería", "Cámara fija"),
        "et": ("Kuva kell", "Valmis", "Stseen", "Tugev vihm", "Igal kuvaril erinev vaade", "Säästa akutoitel energiat", "Liikumatu kaamera"),
        "fi": ("Näytä kello", "Valmis", "Näkymä", "Rankkasade", "Eri näkymä jokaisella näytöllä", "Säästä virtaa akkukäytössä", "Liikkumaton kamera"),
        "fr": ("Afficher l’horloge", "OK", "Scène", "Pluie intense", "Vue différente sur chaque écran", "Économiser l’énergie sur batterie", "Caméra fixe"),
        "gu": ("ઘડિયાળ બતાવો", "થઈ ગયું", "દૃશ્ય", "ભારે વરસાદ", "દરેક ડિસ્પ્લે પર અલગ દૃશ્ય", "બેટરી પર ઊર્જા બચાવો", "સ્થિર કૅમેરા"),
        "he": ("הצגת שעון", "סיום", "סצנה", "גשם כבד", "תצוגה שונה בכל מסך", "חיסכון באנרגיה בסוללה", "מצלמה נייחת"),
        "hi": ("घड़ी दिखाएँ", "पूर्ण", "दृश्य", "तेज़ बारिश", "हर डिस्प्ले पर अलग दृश्य", "बैटरी पर ऊर्जा बचाएँ", "स्थिर कैमरा"),
        "hr": ("Prikaži sat", "Gotovo", "Scena", "Jaka kiša", "Drugačiji prikaz na svakom zaslonu", "Štedi energiju na bateriji", "Nepomična kamera"),
        "hu": ("Óra megjelenítése", "Kész", "Jelenet", "Erős eső", "Eltérő nézet minden kijelzőn", "Energiatakarékosság akkumulátoron", "Mozdulatlan kamera"),
        "id": ("Tampilkan jam", "Selesai", "Adegan", "Hujan lebat", "Tampilan berbeda di setiap layar", "Hemat energi saat pakai baterai", "Kamera diam"),
        "it": ("Mostra orologio", "Fine", "Scena", "Pioggia intensa", "Vista diversa su ogni schermo", "Risparmia energia a batteria", "Telecamera fissa"),
        "ja": ("時計を表示", "完了", "シーン", "強い雨", "ディスプレイごとに異なる景色", "バッテリー使用時に省電力", "カメラを固定"),
        "kk": ("Сағатты көрсету", "Дайын", "Көрініс", "Нөсер жаңбыр", "Әр дисплейде әртүрлі көрініс", "Батареяда қуатты үнемдеу", "Қозғалмайтын камера"),
        "kn": ("ಗಡಿಯಾರ ತೋರಿಸಿ", "ಮುಗಿದಿದೆ", "ದೃಶ್ಯ", "ಭಾರೀ ಮಳೆ", "ಪ್ರತಿ ಡಿಸ್‌ಪ್ಲೇಯಲ್ಲಿ ವಿಭಿನ್ನ ನೋಟ", "ಬ್ಯಾಟರಿಯಲ್ಲಿ ಶಕ್ತಿ ಉಳಿಸಿ", "ಸ್ಥಿರ ಕ್ಯಾಮೆರಾ"),
        "ko": ("시계 표시", "완료", "장면", "강한 비", "디스플레이마다 다른 풍경", "배터리 사용 시 절전", "카메라 고정"),
        "lt": ("Rodyti laikrodį", "Atlikta", "Scena", "Smarkus lietus", "Skirtingas vaizdas kiekviename ekrane", "Taupyti energiją naudojant akumuliatorių", "Nejudanti kamera"),
        "lv": ("Rādīt pulksteni", "Gatavs", "Aina", "Stiprs lietus", "Atšķirīgs skats katrā displejā", "Taupīt enerģiju, darbojoties ar akumulatoru", "Nekustīga kamera"),
        "ml": ("ക്ലോക്ക് കാണിക്കുക", "പൂർത്തിയായി", "ദൃശ്യം", "കനത്ത മഴ", "ഓരോ ഡിസ്‌പ്ലേയിലും വ്യത്യസ്ത കാഴ്ച", "ബാറ്ററിയിൽ ഊർജം ലാഭിക്കുക", "സ്ഥിരമായ ക്യാമറ"),
        "mr": ("घड्याळ दाखवा", "पूर्ण झाले", "दृश्य", "मुसळधार पाऊस", "प्रत्येक डिस्प्लेवर वेगळे दृश्य", "बॅटरीवर ऊर्जा वाचवा", "स्थिर कॅमेरा"),
        "ms": ("Tunjukkan jam", "Selesai", "Adegan", "Hujan lebat", "Pandangan berbeza pada setiap paparan", "Jimat tenaga semasa guna bateri", "Kamera pegun"),
        "nb": ("Vis klokke", "Ferdig", "Scene", "Kraftig regn", "Ulik visning på hver skjerm", "Spar energi på batteri", "Stillestående kamera"),
        "nl": ("Toon klok", "Gereed", "Scène", "Hevige regen", "Ander beeld op elk scherm", "Energie besparen op batterij", "Stilstaande camera"),
        "or": ("ଘଣ୍ଟା ଦେଖାନ୍ତୁ", "ହୋଇଗଲା", "ଦୃଶ୍ୟ", "ପ୍ରବଳ ବର୍ଷା", "ପ୍ରତ୍ୟେକ ଡିସପ୍ଲେରେ ଭିନ୍ନ ଦୃଶ୍ୟ", "ବ୍ୟାଟେରୀରେ ଶକ୍ତି ସଞ୍ଚୟ", "ସ୍ଥିର କ୍ୟାମେରା"),
        "pa": ("ਘੜੀ ਦਿਖਾਓ", "ਹੋ ਗਿਆ", "ਦ੍ਰਿਸ਼", "ਭਾਰੀ ਮੀਂਹ", "ਹਰ ਡਿਸਪਲੇ ਉੱਤੇ ਵੱਖਰਾ ਦ੍ਰਿਸ਼", "ਬੈਟਰੀ ਉੱਤੇ ਊਰਜਾ ਬਚਾਓ", "ਸਥਿਰ ਕੈਮਰਾ"),
        "pl": ("Wyświetlaj zegar", "Gotowe", "Scena", "Intensywny deszcz", "Różne ujęcia na każdym ekranie", "Oszczędzaj energię na baterii", "Nieruchoma kamera"),
        "pt": ("Mostrar relógio", "OK", "Cena", "Chuva intensa", "Vista diferente em cada tela", "Economizar energia na bateria", "Câmera fixa"),
        "ro": ("Afișează ceasul", "Gata", "Scenă", "Ploaie torențială", "Imagine diferită pe fiecare ecran", "Economisește energie pe baterie", "Cameră fixă"),
        "ru": ("Показывать часы", "Готово", "Сцена", "Сильный дождь", "Разный вид на каждом дисплее", "Экономить энергию от аккумулятора", "Неподвижная камера"),
        "sk": ("Zobrazovať hodiny", "Hotovo", "Scéna", "Silný dážď", "Iný pohľad na každom displeji", "Šetriť energiu na batérii", "Nehybná kamera"),
        "sl": ("Prikaži uro", "Končano", "Prizor", "Močan dež", "Drugačen pogled na vsakem zaslonu", "Varčuj z energijo na bateriji", "Mirujoča kamera"),
        "sr": ("Прикажи сат", "Готово", "Сцена", "Јака киша", "Различит приказ на сваком екрану", "Штеди енергију на батерији", "Непомична камера"),
        "sv": ("Visa klocka", "Klar", "Scen", "Kraftigt regn", "Olika vy på varje skärm", "Spara energi på batteri", "Stillastående kamera"),
        "ta": ("கடிகாரத்தைக் காட்டு", "முடிந்தது", "காட்சி", "கனமழை", "ஒவ்வொரு திரையிலும் வேறு காட்சி", "பேட்டரியில் ஆற்றலைச் சேமி", "நிலையான கேமரா"),
        "te": ("గడియారం చూపించు", "పూర్తయింది", "దృశ్యం", "భారీ వర్షం", "ప్రతి డిస్‌ప్లేలో వేరే దృశ్యం", "బ్యాటరీపై శక్తిని ఆదా చేయి", "స్థిర కెమెరా"),
        "th": ("แสดงนาฬิกา", "เสร็จสิ้น", "ฉาก", "ฝนตกหนัก", "มุมมองต่างกันในแต่ละจอ", "ประหยัดพลังงานเมื่อใช้แบตเตอรี่", "กล้องนิ่ง"),
        "tr": ("Saati göster", "Bitti", "Sahne", "Şiddetli yağmur", "Her ekranda farklı görünüm", "Pilde enerji tasarrufu", "Sabit kamera"),
        "uk": ("Показувати годинник", "Готово", "Сцена", "Сильний дощ", "Різний вигляд на кожному дисплеї", "Заощаджувати енергію від акумулятора", "Нерухома камера"),
        "ur": ("گھڑی دکھائیں", "ہو گیا", "منظر", "تیز بارش", "ہر ڈسپلے پر مختلف منظر", "بیٹری پر توانائی بچائیں", "ساکن کیمرا"),
        "vi": ("Hiển thị đồng hồ", "Xong", "Cảnh", "Mưa lớn", "Cảnh khác nhau trên mỗi màn hình", "Tiết kiệm năng lượng khi dùng pin", "Camera cố định"),
        "zh-Hans": ("显示时钟", "完成", "场景", "大雨", "每个显示器显示不同画面", "使用电池时节能", "固定镜头"),
        "zh-Hant": ("顯示時鐘", "完成", "場景", "大雨", "每部顯示器顯示不同畫面", "使用電池時節能", "固定鏡頭"),
    ]

    private static var entry: (String, String, String, String, String, String, String) {
        for id in Locale.preferredLanguages {
            let locale = Locale(identifier: id)
            let language = locale.language.languageCode?.identifier ?? id
            if language == "zh" {
                let script = locale.language.script?.identifier
                let region = locale.region?.identifier
                let traditional = script == "Hant" || (script == nil && ["TW", "HK", "MO"].contains(region ?? ""))
                return table[traditional ? "zh-Hant" : "zh-Hans"]!
            }
            if language == "no" || language == "nn" { return table["nb"]! }
            if let e = table[language] { return e }
        }
        return table["en"]!
    }

    /// [language: (Street, River, Skyscrapers, Landing, Airport, Traffic, Christmas Tree)] — "Tokyo" stays the same everywhere.
    private static let sceneNames: [String: (String, String, String, String, String, String, String)] = [
        "ar": ("الشارع", "النهر", "ناطحات السحاب", "الهبوط", "المطار", "الازدحام", "شجرة الميلاد"),
        "bg": ("Улица", "Река", "Небостъргачи", "Кацане", "Летище", "Задръстване", "Елха"),
        "bn": ("রাস্তা", "নদী", "গগনচুম্বী", "অবতরণ", "বিমানবন্দর", "যানজট", "ক্রিসমাস ট্রি"),
        "ca": ("Carrer", "Riu", "Gratacels", "Aterratge", "Aeroport", "Embús", "Arbre de Nadal"),
        "cs": ("Ulice", "Řeka", "Mrakodrapy", "Přistání", "Letiště", "Zácpa", "Vánoční stromek"),
        "da": ("Gade", "Flod", "Skyskrabere", "Landing", "Lufthavn", "Kø", "Juletræ"),
        "de": ("Straße", "Fluss", "Wolkenkratzer", "Landung", "Flughafen", "Stau", "Weihnachtsbaum"),
        "el": ("Δρόμος", "Ποτάμι", "Ουρανοξύστες", "Προσγείωση", "Αεροδρόμιο", "Μποτιλιάρισμα", "Χριστουγεννιάτικο δέντρο"),
        "en": ("Street", "River", "Skyscrapers", "Landing", "Airport", "Traffic", "Christmas Tree"),
        "es": ("Calle", "Río", "Rascacielos", "Aterrizaje", "Aeropuerto", "Atasco", "Árbol de Navidad"),
        "et": ("Tänav", "Jõgi", "Pilvelõhkujad", "Maandumine", "Lennujaam", "Ummik", "Jõulukuusk"),
        "fi": ("Katu", "Joki", "Pilvenpiirtäjät", "Laskeutuminen", "Lentokenttä", "Ruuhka", "Joulukuusi"),
        "fr": ("Rue", "Rivière", "Gratte-ciel", "Atterrissage", "Aéroport", "Embouteillage", "Sapin de Noël"),
        "gu": ("શેરી", "નદી", "ગગનચુંબી ઇમારતો", "ઉતરાણ", "હવાઈ મથક", "ટ્રાફિક જામ", "ક્રિસમસ ટ્રી"),
        "he": ("רחוב", "נהר", "גורדי שחקים", "נחיתה", "שדה תעופה", "פקק", "עץ חג המולד"),
        "hi": ("सड़क", "नदी", "गगनचुंबी इमारतें", "लैंडिंग", "हवाई अड्डा", "ट्रैफ़िक जाम", "क्रिसमस ट्री"),
        "hr": ("Ulica", "Rijeka", "Neboderi", "Slijetanje", "Zračna luka", "Gužva", "Božićno drvce"),
        "hu": ("Utca", "Folyó", "Felhőkarcolók", "Leszállás", "Repülőtér", "Dugó", "Karácsonyfa"),
        "id": ("Jalan", "Sungai", "Gedung pencakar langit", "Pendaratan", "Bandara", "Kemacetan", "Pohon Natal"),
        "it": ("Strada", "Fiume", "Grattacieli", "Atterraggio", "Aeroporto", "Ingorgo", "Albero di Natale"),
        "ja": ("通り", "川", "高層ビル", "着陸", "空港", "渋滞", "クリスマスツリー"),
        "kk": ("Көше", "Өзен", "Зәулім ғимараттар", "Қону", "Әуежай", "Кептеліс", "Шырша"),
        "kn": ("ರಸ್ತೆ", "ನದಿ", "ಗಗನಚುಂಬಿ ಕಟ್ಟಡಗಳು", "ಇಳಿಯುವಿಕೆ", "ವಿಮಾನ ನಿಲ್ದಾಣ", "ಟ್ರಾಫಿಕ್ ಜಾಮ್", "ಕ್ರಿಸ್ಮಸ್ ಮರ"),
        "ko": ("거리", "강", "고층 빌딩", "착륙", "공항", "교통 체증", "크리스마스 트리"),
        "lt": ("Gatvė", "Upė", "Dangoraižiai", "Nusileidimas", "Oro uostas", "Spūstis", "Eglutė"),
        "lv": ("Iela", "Upe", "Debesskrāpji", "Nolaišanās", "Lidosta", "Sastrēgums", "Ziemassvētku egle"),
        "ml": ("തെരുവ്", "നദി", "അംബരചുംബികൾ", "ലാൻഡിംഗ്", "വിമാനത്താവളം", "ഗതാഗതക്കുരുക്ക്", "ക്രിസ്മസ് ട്രീ"),
        "mr": ("रस्ता", "नदी", "गगनचुंबी इमारती", "लँडिंग", "विमानतळ", "वाहतूक कोंडी", "ख्रिसमस ट्री"),
        "ms": ("Jalan", "Sungai", "Pencakar langit", "Pendaratan", "Lapangan terbang", "Kesesakan", "Pokok Krismas"),
        "nb": ("Gate", "Elv", "Skyskrapere", "Landing", "Flyplass", "Kø", "Juletre"),
        "nl": ("Straat", "Rivier", "Wolkenkrabbers", "Landing", "Luchthaven", "File", "Kerstboom"),
        "or": ("ରାସ୍ତା", "ନଦୀ", "ଗଗନଚୁମ୍ବୀ ଅଟ୍ଟାଳିକା", "ଅବତରଣ", "ବିମାନବନ୍ଦର", "ଟ୍ରାଫିକ ଜାମ", "ଖ୍ରୀଷ୍ଟମାସ ଗଛ"),
        "pa": ("ਗਲੀ", "ਨਦੀ", "ਗਗਨਚੁੰਬੀ ਇਮਾਰਤਾਂ", "ਲੈਂਡਿੰਗ", "ਹਵਾਈ ਅੱਡਾ", "ਟ੍ਰੈਫਿਕ ਜਾਮ", "ਕ੍ਰਿਸਮਸ ਟ੍ਰੀ"),
        "pl": ("Ulica", "Rzeka", "Wieżowce", "Lądowanie", "Lotnisko", "Korek", "Choinka"),
        "pt": ("Rua", "Rio", "Arranha-céus", "Pouso", "Aeroporto", "Engarrafamento", "Árvore de Natal"),
        "ro": ("Stradă", "Râu", "Zgârie-nori", "Aterizare", "Aeroport", "Ambuteiaj", "Brad de Crăciun"),
        "ru": ("Улица", "Река", "Небоскрёбы", "Посадка", "Аэропорт", "Пробка", "Ёлка"),
        "sk": ("Ulica", "Rieka", "Mrakodrapy", "Pristátie", "Letisko", "Zápcha", "Vianočný stromček"),
        "sl": ("Ulica", "Reka", "Nebotičniki", "Pristanek", "Letališče", "Zastoj", "Božično drevo"),
        "sr": ("Улица", "Река", "Небодери", "Слетање", "Аеродром", "Гужва", "Јелка"),
        "sv": ("Gata", "Flod", "Skyskrapor", "Landning", "Flygplats", "Kö", "Julgran"),
        "ta": ("தெரு", "நதி", "வானளாவிகள்", "தரையிறக்கம்", "விமான நிலையம்", "போக்குவரத்து நெரிசல்", "கிறிஸ்துமஸ் மரம்"),
        "te": ("వీధి", "నది", "ఆకాశహర్మ్యాలు", "ల్యాండింగ్", "విమానాశ్రయం", "ట్రాఫిక్ జామ్", "క్రిస్మస్ చెట్టు"),
        "th": ("ถนน", "แม่น้ำ", "ตึกระฟ้า", "การลงจอด", "สนามบิน", "รถติด", "ต้นคริสต์มาส"),
        "tr": ("Sokak", "Nehir", "Gökdelenler", "İniş", "Havalimanı", "Trafik", "Noel ağacı"),
        "uk": ("Вулиця", "Річка", "Хмарочоси", "Посадка", "Аеропорт", "Затор", "Ялинка"),
        "ur": ("گلی", "دریا", "فلک بوس عمارتیں", "لینڈنگ", "ہوائی اڈہ", "ٹریفک جام", "کرسمس ٹری"),
        "vi": ("Đường phố", "Dòng sông", "Nhà chọc trời", "Hạ cánh", "Sân bay", "Kẹt xe", "Cây thông Noel"),
        "zh-Hans": ("街道", "河流", "摩天大楼", "着陆", "机场", "堵车", "圣诞树"),
        "zh-Hant": ("街道", "河流", "摩天大樓", "降落", "機場", "塞車", "聖誕樹"),
    ]

    /// The best match for the user's languages (Chinese script by region, Norwegian → Bokmål).
    private static func lookup<T>(_ t: [String: T]) -> T {
        for id in Locale.preferredLanguages {
            let locale = Locale(identifier: id)
            let language = locale.language.languageCode?.identifier ?? id
            if language == "zh" {
                let script = locale.language.script?.identifier
                let region = locale.region?.identifier
                let traditional = script == "Hant" || (script == nil && ["TW", "HK", "MO"].contains(region ?? ""))
                if let e = t[traditional ? "zh-Hant" : "zh-Hans"] { return e }
            }
            if language == "no" || language == "nn", let e = t["nb"] { return e }
            if let e = t[language] { return e }
        }
        return t["en"]!
    }

    static var street: String { lookup(sceneNames).0 }
    static var river: String { lookup(sceneNames).1 }
    static var towers: String { lookup(sceneNames).2 }
    static var landing: String { lookup(sceneNames).3 }
    static var airport: String { lookup(sceneNames).4 }
    static var traffic: String { lookup(sceneNames).5 }
    static var christmas: String { lookup(sceneNames).6 }

    static var showClock: String { entry.0 }
    static var done: String { entry.1 }
    static var scene: String { entry.2 }
    static var heavyRain: String { entry.3 }
    static var differentViews: String { entry.4 }
    static var powerSaving: String { entry.5 }
    static var stillCamera: String { entry.6 }
}

/// Diagnostics: `log stream --predicate 'subsystem == "com.chadlipscomb.Rainscreen"' --level debug`
let rainLog = Logger(subsystem: "com.chadlipscomb.Rainscreen", category: "options")

// MARK: - Options sheet

final class RainOptionsSheet: NSObject {

    let window: NSWindow
    private let toggle = NSSwitch()
    private let heavyToggle = NSSwitch()
    private let timeControl = NSSegmentedControl(labels: ["Auto", "Day", "Night"], trackingMode: .selectOne, target: nil, action: nil)
    private let viewsToggle = NSSwitch()
    private let powerToggle = NSSwitch()
    private let stillToggle = NSSwitch()
    private let scenes = NSPopUpButton(frame: .zero, pullsDown: false)
    private let imageName = NSTextField(labelWithString: "")
    private let dimSlider = NSSlider(value: 0, minValue: 0, maxValue: RainOptions.maxBackdropDim, target: nil, action: nil)
    private let dimValue = NSTextField(labelWithString: "")
    private let dimLabel = NSTextField(labelWithString: "Dim background")
    /// A live, small copy of the screen saver: every option shows its effect as it is changed.
    private let preview = RainView(frame: NSRect(x: 0, y: 0, width: 300, height: 169), isPreview: true)
    private let accessNote = NSTextField(wrappingLabelWithString: "")
    private let accessButton = NSButton(title: "Allow…", target: nil, action: nil)
    private var accessRow: NSStackView?
    private var accessTimer: Timer?
    var onClockChange: (Bool) -> Void = { _ in }
    var onHeavyRainChange: (Bool) -> Void = { _ in }
    var onPowerSavingChange: (Bool) -> Void = { _ in }
    var onStillCameraChange: (Bool) -> Void = { _ in }

    /// A new sheet is made for every request (see `RainView.configureSheet`); the window is
    /// never released on close, so the host can't end up holding a dead one.
    override init() {
        // The sheet may be hosted by a different process than the one that last
        // wrote the options; do not display that process's cached values.
        RainOptions.refresh()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 160),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        super.init()

        scenes.addItems(withTitles: RainScene.allCases.map(\.title))
        scenes.selectItem(at: RainScene.allCases.firstIndex(of: RainOptions.scene) ?? 0)
        scenes.target = self
        scenes.action = #selector(sceneChosen(_:))

        toggle.state = RainOptions.showClock ? .on : .off
        toggle.target = self
        toggle.action = #selector(toggled(_:))

        func row(_ title: String, _ control: NSView) -> NSStackView {
            let label = NSTextField(labelWithString: title)
            label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            let r = NSStackView(views: [label, NSView(), control])
            r.orientation = .horizontal
            r.distribution = .fill
            r.alignment = .centerY
            return r
        }
        let sceneRow = row(RainStrings.scene, scenes)

        // Custom Image: the chosen picture's name and a button to pick another
        imageName.textColor = .secondaryLabelColor
        imageName.lineBreakMode = .byTruncatingMiddle
        imageName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageName.widthAnchor.constraint(lessThanOrEqualToConstant: 150).isActive = true
        let choose = NSButton(title: "Choose…", target: self, action: #selector(chooseImage(_:)))
        choose.bezelStyle = .push
        let picker = NSStackView(views: [imageName, choose])
        picker.orientation = .horizontal
        picker.spacing = 8
        let imageRow = row("Custom image", picker)

        // how dark the picture behind the glass is (Last Screen and Custom Image)
        dimSlider.target = self
        dimSlider.action = #selector(dimChanged(_:))
        dimSlider.isContinuous = true
        dimSlider.widthAnchor.constraint(equalToConstant: 130).isActive = true
        dimValue.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        dimValue.textColor = .secondaryLabelColor
        dimValue.alignment = .right
        dimValue.widthAnchor.constraint(equalToConstant: 34).isActive = true
        let dimControl = NSStackView(views: [dimSlider, dimValue])
        dimControl.orientation = .horizontal
        dimControl.spacing = 6
        dimLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        let dimRow = NSStackView(views: [dimLabel, NSView(), dimControl])
        dimRow.orientation = .horizontal
        dimRow.distribution = .fill
        dimRow.alignment = .centerY

        // live preview: the saver itself, small. It follows the options through the same
        // notifications as the real one.
        let previewBox = NSView()
        previewBox.wantsLayer = true
        previewBox.layer?.cornerRadius = 8
        previewBox.layer?.masksToBounds = true
        previewBox.layer?.backgroundColor = NSColor.black.cgColor
        previewBox.heightAnchor.constraint(equalTo: previewBox.widthAnchor, multiplier: 9.0 / 16.0).isActive = true
        if let preview {
            preview.translatesAutoresizingMaskIntoConstraints = false
            previewBox.addSubview(preview)
            NSLayoutConstraint.activate([
                preview.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor),
                preview.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor),
                preview.topAnchor.constraint(equalTo: previewBox.topAnchor),
                preview.bottomAnchor.constraint(equalTo: previewBox.bottomAnchor),
            ])
            preview.startAnimation()
        }

        // Last Screen: without the Screen Recording permission macOS shows the saver the
        // desktop picture only, so say so and offer to ask for it
        accessNote.stringValue = RainView.usesDesktopPicture ? "" : "macOS does not let a screen saver record the screen, so Last Screen shows the desktop picture. For your real screen, run Rainscreen Wallpaper and turn on “Show My Screen in the Screen Saver” in its menu."
        accessButton.isHidden = true
        accessNote.font = .systemFont(ofSize: 11)
        accessNote.textColor = .secondaryLabelColor
        accessNote.preferredMaxLayoutWidth = 210
        accessButton.target = self
        accessButton.action = #selector(allowScreenAccess(_:))
        accessButton.bezelStyle = .push
        accessButton.controlSize = .small
        accessButton.setContentHuggingPriority(.required, for: .horizontal)
        let access = NSStackView(views: [accessNote, accessButton])
        access.orientation = .horizontal
        access.alignment = .centerY
        access.spacing = 10
        accessRow = access
        updatePictureRows()
        let clockRow = row(RainStrings.showClock, toggle)
        timeControl.selectedSegment = RainOptions.timeOfDay.rawValue
        timeControl.target = self
        timeControl.action = #selector(timeChanged(_:))
        timeControl.controlSize = .small
        let timeRow = row("Time of day", timeControl)

        heavyToggle.state = RainOptions.heavyRain ? .on : .off
        heavyToggle.target = self
        heavyToggle.action = #selector(heavyToggled(_:))
        let heavyRow = row(RainStrings.heavyRain, heavyToggle)
        viewsToggle.state = RainOptions.differentViews ? .on : .off
        viewsToggle.target = self
        viewsToggle.action = #selector(viewsToggled(_:))
        let viewsRow = row(RainStrings.differentViews, viewsToggle)
        powerToggle.state = RainOptions.powerSaving ? .on : .off
        powerToggle.target = self
        powerToggle.action = #selector(powerToggled(_:))
        let powerRow = row(RainStrings.powerSaving, powerToggle)
        stillToggle.state = RainOptions.stillCamera ? .on : .off
        stillToggle.target = self
        stillToggle.action = #selector(stillToggled(_:))
        let stillRow = row(RainStrings.stillCamera, stillToggle)

        let done = NSButton(title: RainStrings.done, target: self, action: #selector(close(_:)))
        done.bezelStyle = .push
        done.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), done])
        buttons.orientation = .horizontal

        // header: name and version, the project page, then a hairline above the options
        let version = Bundle(for: RainView.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let title = NSTextField(labelWithString: version.isEmpty ? "Rainscreen" : "Rainscreen \(version)")
        title.font = .systemFont(ofSize: 20, weight: .semibold)

        let link = NSButton(title: "", target: self, action: #selector(openProjectPage(_:)))
        link.isBordered = false
        link.attributedTitle = NSAttributedString(string: Self.projectURL.host.map { $0 + Self.projectURL.path } ?? "", attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.linkColor,
        ])
        link.toolTip = Self.projectURL.absoluteString

        let separator = NSBox()
        separator.boxType = .separator

        let stack = NSStackView(views: [title, link, separator, previewBox, sceneRow, access, imageRow, dimRow, timeRow, viewsRow, heavyRow, clockRow, stillRow, powerRow, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 20
        stack.setCustomSpacing(2, after: title)
        stack.setCustomSpacing(14, after: link)
        stack.setCustomSpacing(16, after: separator)
        stack.setCustomSpacing(10, after: sceneRow)
        stack.detachesHiddenViews = true
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for v in [separator, previewBox, sceneRow, access, imageRow, dimRow, timeRow, viewsRow, heavyRow, clockRow, stillRow, powerRow, buttons] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        }

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 340),
        ])
        window.contentView = content
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        window.setContentSize(NSSize(width: max(size.width, 340), height: max(size.height, 150)))
    }

    private static let projectURL = URL(string: "https://github.com/chadlipscomb/rain")!

    @objc private func openProjectPage(_ sender: Any?) {
        NSWorkspace.shared.open(Self.projectURL)
    }

    /// Shows the stored settings (they may have changed since the sheet was last open).
    func refresh() {
        RainOptions.refresh()
        toggle.state = RainOptions.showClock ? .on : .off
        heavyToggle.state = RainOptions.heavyRain ? .on : .off
        viewsToggle.state = RainOptions.differentViews ? .on : .off
        powerToggle.state = RainOptions.powerSaving ? .on : .off
        stillToggle.state = RainOptions.stillCamera ? .on : .off
        scenes.selectItem(at: RainScene.allCases.firstIndex(of: RainOptions.scene) ?? 0)
        updatePictureRows()
    }

    /// The chosen picture's name, and the Screen Recording hint while it applies.
    private func updatePictureRows() {
        imageName.stringValue = RainOptions.customImageName ?? "None"
        imageName.toolTip = RainOptions.customImageName
        // dimming applies to the pictures only, not to the built-in scenes
        let picture = RainOptions.scene.isPicture
        dimSlider.isEnabled = picture
        dimLabel.textColor = picture ? .labelColor : .disabledControlTextColor
        dimSlider.doubleValue = RainOptions.backdropDim
        dimValue.stringValue = "\(Int((RainOptions.backdropDim * 100).rounded())) %"
        accessRow?.isHidden = RainOptions.scene != .screen || RainView.usesDesktopPicture
        fitWindow()
    }

    private func fitWindow() {
        guard let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        guard size.height > 1 else { return }                 // not laid out yet (still in init)
        window.setContentSize(NSSize(width: max(size.width, 340), height: max(size.height, 150)))
    }

    @objc private func dimChanged(_ sender: NSSlider) {
        let value = (sender.doubleValue * 20).rounded() / 20          // 5 % steps
        guard abs(value - RainOptions.backdropDim) > 0.001 else { return }
        RainOptions.backdropDim = value
        dimValue.stringValue = "\(Int((value * 100).rounded())) %"
    }

    @objc private func chooseImage(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        RainOptions.setCustomImage(url)
        // picking a picture is asking to see it
        if RainOptions.scene != .custom { RainOptions.scene = .custom }
        refresh()
    }

    /// Asks macOS for Screen Recording access, which also adds the host to the list in
    /// Privacy & Security. Inside the sandboxed screen saver host the system prompt often
    /// never appears, so the list itself is opened on every click, and the row is
    /// re-checked for a while so it goes away once the switch is on.
    @objc private func allowScreenAccess(_ sender: Any?) {
        let granted = ScreenBackground.requestPermission()
        rainLog.info("screen recording request: granted=\(granted, privacy: .public)")
        if granted { updatePictureRows(); return }
        fitWindow()
        for link in ["x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture",
                     "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"] {
            if let url = URL(string: link), NSWorkspace.shared.open(url) { break }
        }
        accessTimer?.invalidate()
        var checks = 0
        accessTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            checks += 1
            guard checks < 150, !ScreenBackground.hasPermission else {
                timer.invalidate()
                self?.updatePictureRows()
                return
            }
        }
    }

    @objc private func timeChanged(_ sender: NSSegmentedControl) {
        RainOptions.timeOfDay = RainTimeOfDay(rawValue: sender.selectedSegment) ?? .auto
    }

    @objc private func heavyToggled(_ sender: NSSwitch) {
        let on = sender.state == .on
        RainOptions.heavyRain = on
        onHeavyRainChange(on)
    }

    @objc private func powerToggled(_ sender: NSSwitch) {
        let on = sender.state == .on
        RainOptions.powerSaving = on
        onPowerSavingChange(on)
    }

    @objc private func stillToggled(_ sender: NSSwitch) {
        let on = sender.state == .on
        RainOptions.stillCamera = on
        onStillCameraChange(on)
    }

    @objc private func viewsToggled(_ sender: NSSwitch) {
        let on = sender.state == .on
        RainOptions.differentViews = on
    }

    @objc private func toggled(_ sender: NSSwitch) {
        let on = sender.state == .on
        RainOptions.showClock = on
        onClockChange(on)
    }

    @objc private func sceneChosen(_ sender: NSPopUpButton) {
        let i = max(0, sender.indexOfSelectedItem)
        let scene = RainScene.allCases[min(i, RainScene.allCases.count - 1)]
        RainOptions.scene = scene
        updatePictureRows()
    }

    @objc private func close(_ sender: Any?) {
        dismiss()
    }

    /// The sheet is on a host window that never reached the screen. This process may not
    /// show windows of its own (it is a view service), so end the sheet, which lets System
    /// Settings carry on, and ask Rainscreen Wallpaper to show the options instead: its
    /// options are handed to the screen saver anyway.
    func handOverToApp() {
        dismiss()
        guard let url = URL(string: "rainscreen://options") else { return }
        let opened = NSWorkspace.shared.open(url)
        rainLog.info("asked Rainscreen Wallpaper for the options: \(opened, privacy: .public)")
    }

    private(set) var isDismissed = false

    /// Ends the sheet however it was presented, and takes it off screen: on its parent window
    /// (the modern way), or — when the host began it as an application-modal sheet with no
    /// parent we can see — with the legacy `NSApp.endSheet(_:)`, called by selector to keep
    /// the deprecated API out of sight. Taking it off screen without ending it would leave
    /// System Settings believing it is still open.
    ///
    /// Known macOS 26 bug, not ours: after Options → Done → Done → Screen Saver, System Settings
    /// gives the preview a dead host window, and Options shows nothing until it is relaunched.
    func dismiss() {
        isDismissed = true
        accessTimer?.invalidate()
        preview?.stopAnimation()
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else if let parent = NSApp.windows.first(where: { $0.attachedSheet === window }) {
            parent.endSheet(window)
        } else if window.isSheet || window.isVisible {
            NSApp.perform(NSSelectorFromString("endSheet:"), with: window)
        }
        window.orderOut(nil)
        rainLog.debug("options sheet dismissed")
    }
}
