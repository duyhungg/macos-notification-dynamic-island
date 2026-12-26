import Testing
@testable import DynamicNotiCore

@Suite("VietnameseTelexEngine Tests")
struct VietnameseTelexEngineTests {
    @Test("Transforms standard Vietnamese Telex sentences accurately in NFC")
    func standardVietnameseSentences() {
        var engine = VietnameseTelexEngine(modernTonePlacement: true, autoRestoreEnglish: true)
        let typed = "Tooi ddang gox tieengs Vieetj treen Notch Space cuwcj muwowtj!"
        let output = engine.processSequence(typed)
        #expect(output == "Tôi đang gõ tiếng Việt trên Notch Space cực mượt!")
        #expect(engine.processSequence(" naof saof baof chaof vaof laij maij taij nhaf") == " nào sào bào chào vào lại mại tại nhà")
        #expect(engine.processSequence(" nafo nayf nafy baf maf laf") == " nào này này bà mà là")
    }

    @Test("Handles compound uo/ua horns, qu/gi clusters, and uppercase letters")
    func complexClustersAndCasing() {
        var engine = VietnameseTelexEngine()
        #expect(engine.processSequence("thuowng ") == "thương ")
        #expect(engine.processSequence("thuongw ") == "thương ")
        #expect(engine.processSequence("dduwowcj ") == "được ")
        #expect(engine.processSequence("huwowu ") == "hươu ")
        #expect(engine.processSequence("ruwowuj ") == "rượu ")
        #expect(engine.processSequence("muaw ") == "mưa ")
        #expect(engine.processSequence("quaw ") == "quă ")
        #expect(engine.processSequence("quow ") == "quơ ")
        #expect(engine.processSequence("quoocs ") == "quốc ")
        #expect(engine.processSequence("quys ") == "quý ")
        #expect(engine.processSequence("gif ") == "gì ")
        #expect(engine.processSequence("ginf ") == "gìn ")
        #expect(engine.processSequence("giuwax ") == "giữa ")
        #expect(engine.processSequence("giuwowngf ") == "giường ")
        #expect(engine.processSequence("gieets ") == "giết ")
        #expect(engine.processSequence("VIEETJ NAM ") == "VIỆT NAM ")
        #expect(engine.processSequence("DDoocj laapj ") == "Độc lập ")
    }

    @Test("Supports dynamic tone repositioning and Modern vs Traditional tone rules")
    func toneRepositioningAndStyles() {
        var modern = VietnameseTelexEngine(modernTonePlacement: true)
        #expect(modern.processSequence("hoaf ") == "hoà ")
        #expect(modern.processSequence("khoer ") == "khoẻ ")
        #expect(modern.processSequence("tuys ") == "tuý ")
        // Dynamic shift when coda is typed after tone
        #expect(modern.processSequence("hoafn ") == "hoàn ")
        #expect(modern.processSequence("tuyseet ") == "tuyết ")

        var traditional = VietnameseTelexEngine(modernTonePlacement: false)
        #expect(traditional.processSequence("hoaf ") == "hòa ")
        #expect(traditional.processSequence("khoer ") == "khỏe ")
        #expect(traditional.processSequence("tuys ") == "túy ")
        #expect(traditional.processSequence("hoafn ") == "hoàn ")
    }

    @Test("Supports tone removal with z, double-tap undo, and bracket shortcuts")
    func undoAndBracketShortcuts() {
        var engine = VietnameseTelexEngine()
        #expect(engine.processSequence("tooisz ") == "tôi ")
        #expect(engine.processSequence("ass ") == "as ")
        #expect(engine.processSequence("aww ") == "aw ")
        #expect(engine.processSequence("ddd ") == "dd ")
        #expect(engine.processSequence("aaa ") == "aa ")
        #expect(engine.processSequence("nh[ ") == "như ")
        #expect(engine.processSequence("m]s ") == "mớ ")
        #expect(engine.processSequence("[[ ") == "[ ")
    }

    @Test("Automatically restores English words without corrupting them")
    func autoRestoresEnglishWords() {
        var engine = VietnameseTelexEngine(modernTonePlacement: true, autoRestoreEnglish: true)
        let englishSample = "word world browser push pull swift class update terminal vercel window with server user"
        #expect(engine.processSequence(englishSample) == englishSample)
    }

    @Test("Types Central Highlands names ending in k without breaking English -k words")
    func highlandsPlaceNames() {
        var engine = VietnameseTelexEngine()
        #expect(engine.processSequence("DDawks Lawks ") == "Đắk Lắk ")
        #expect(engine.processSequence("ddawsk lawsk Pawks ") == "đắk lắk Pắk ")
        let english = "task ask desk disk risk book look week seek work park mark dark hawk awk gawk "
        #expect(engine.processSequence(english) == english)
    }

    @Test("Keeps plain u in open thuở but still forms ươ before a coda")
    func openThuo() {
        var engine = VietnameseTelexEngine()
        #expect(engine.processSequence("thuowr thuorw THUOWR ") == "thuở thuở THUỞ ")
        #expect(engine.processSequence("thuowng thuowngf thuowcj thuwowngr ") == "thương thường thược thưởng ")
        #expect(engine.processSequence("muowif tuowi huowu nuowcs ") == "mười tươi hươu nước ")
        #expect(engine.processSequence("thuoww ") == "thuow ")
    }

    @Test("Supports stretched endings used in chat")
    func stretchedEndings() {
        var engine = VietnameseTelexEngine()
        #expect(engine.processSequence("huwfmmmmm uwfmmm huwmmmf ") == "hừmmmmm ừmmm hừmmm ")
        #expect(engine.processSequence("ddiiiii trowfiiii ddaayyyy yeeuuuu gifiii ") == "điiiii trờiiii đâyyyy yêuuuu gìiii ")
        #expect(engine.processSequence("khoongggg thichshhh ddisiii ddcccc ") == "khôngggg thíchhhh đíiii đcccc ")
        #expect(engine.processSequence("quasaaa nhesee HUWFMMM ") == "quáaa nhée HỪMMM ")
        // Backspacing inside the stretched tail keeps the syllable intact
        #expect(engine.processSequence("huwfmmm\u{8}\u{8}mm ") == "hừmmm ")
        // Continuing with another syllable still restores the raw word
        let english = "wanna mutts butts funny matter mattress vision pursuit luxury pixie guru iris retest refeed watt "
        #expect(engine.processSequence(english) == english)
        #expect(engine.processSequence("huwmfmm chiujuuu xiuruu ") == "hừmmm chịuuuu xỉuuu ")
    }

    @Test("Supports informal z and dz onsets")
    func informalOnsets() {
        var engine = VietnameseTelexEngine()
        #expect(engine.processSequence("zaayj zaayjyyy zui zowis zeef zoo dzoo dzaayj Zaayj ") == "zậy zậyyyy zui zới zề zô dzô dzậy Zậy ")
        #expect(engine.processSequence("zoom zooms zero zeros zest zips zone size pizza ") == "zoom zooms zero zeros zest zips zone size pizza ")
    }

    @Test("Handles mid-word Backspace editing and minimal diff actions")
    func backspaceAndMinimalDiff() {
        var engine = VietnameseTelexEngine()
        // Typing 't', 'i', 'e' should all pass through natively
        #expect(engine.processKey("t") == .passThrough)
        #expect(engine.processKey("i") == .passThrough)
        #expect(engine.processKey("e") == .passThrough)
        // Second 'e' replaces only 1 char ('e' -> 'ê'), not the whole word
        #expect(engine.processKey("e") == .replace(backspaces: 1, replacement: "ê"))
        // 'n' and 'g' pass through natively onto "tiê"
        #expect(engine.processKey("n") == .passThrough)
        #expect(engine.processKey("g") == .passThrough)
        // 's' replaces "êng" (3 chars) with "ếng"
        #expect(engine.processKey("s") == .replace(backspaces: 3, replacement: "ếng"))

        // Backspace + retype: "tuyết" -> Backspace -> "tuyế" + "n" -> "tuyến"
        engine.reset()
        #expect(engine.processSequence("tuyeets\u{8}n") == "tuyến")
    }

    @Test("A d typed later in the word strokes the first one")
    func laterDStrokesFirst() {
        var engine = VietnameseTelexEngine()
        #expect(engine.processSequence("dod did dungd dangd DOD Dod ") == "đo đi đung đang ĐO Đo ")
        #expect(engine.processSequence("dosd dodf daauds dadauf doocjd dodoij ") == "đó đò đấu đầu độc đội ")
        #expect(engine.processSequence("duongdwf duocwdj dieendj dienejd dinhdf ") == "đường được điện điện đình ")
        // The usual order is unchanged
        #expect(engine.processSequence("ddo ddi dduwowngf ddieenj ") == "đo đi đường điện ")
        #expect(engine.processKey("d") == .passThrough)
        #expect(engine.processKey("o") == .passThrough)
        #expect(engine.processKey("d") == .replace(backspaces: 2, replacement: "đo"))
    }

    @Test("English d words survive a later d")
    func laterDKeepsEnglish() {
        var engine = VietnameseTelexEngine()
        // One more d gives the English word
        #expect(engine.processSequence("didd dadd dadds didd\u{8}\u{8}") == "did dad dads d")
        engine.reset()
        let english = "daddy diddle dodder didn't dad's died dead defend defended deduce dude dodge demand depend download dedicate add odd dyed dosed diode daydream "
        #expect(engine.processSequence(english) == english)
    }

    @Test("Types rare rimes and marks added after the tone")
    func rareRimes() {
        var engine = VietnameseTelexEngine()
        #expect(engine.processSequence("ngoeof khoeof ngoeoj ngoaos ngoeso ") == "ngoèo khoèo ngoẹo ngoáo ngoéo ")
        #expect(engine.processSequence("luuwj luujw luwuj huuw LUUWJ ") == "lựu lựu lựu hưu LỰU ")
        #expect(engine.processSequence("hueje hueesj huese thuees dduefe ddueef ") == "huệ huệ huế thuế đuề đuề ")
        // Marks may still be typed at the end of the word
        #expect(engine.processSequence("toio daua daya nguoiwf ") == "tôi dâu dây người ")
    }

    @Test("Keeps both letters of English doubles but still drops a tone on purpose")
    func englishDoubleLetters() {
        var engine = VietnameseTelexEngine()
        let english = "password Password PASS office error errors issue issues different message miss boss less sorry tomorrow coffee express married "
        #expect(engine.processSequence(english) == english)
        #expect(engine.processSequence("tesst passt lisst hass thiss usser off possition chesst trusst marrine ")
            == "test past list has this user of position chest trust marine ")
        // Deleting back into the word keeps the screen and the engine in step
        #expect(engine.processSequence("pass\u{8}\u{8}n ") == "pan ")
    }

    @Test("Leaves English alone when its vowels do not exist in Vietnamese")
    func impossibleRimes() {
        var engine = VietnameseTelexEngine()
        let english = "music very before away year your dude nursery tuesday guess guest hues pains trauma theater "
        #expect(engine.processSequence(english) == english)
    }
}
