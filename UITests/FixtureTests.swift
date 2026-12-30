import XCTest

final class FixtureTests: XCTestCase {
    let env = ProcessInfo.processInfo.environment
    var base: String { env["PHONE_BASE"] ?? "http://127.0.0.1:8790" }
    var shots: String { env["SHOTS_DIR"] ?? NSTemporaryDirectory() }
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-uitest", "-serverURL", base]
        app.launchEnvironment["PHONE_BASE"] = base
        app.launch()
        XCTAssertTrue(app.staticTexts["Workspaces"].waitForExistence(timeout: 30), "главная не открылась")
    }

    func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
        try? png.write(to: URL(fileURLWithPath: shots).appendingPathComponent(name + ".png"))
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png"); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    func open(_ title: String) {
        let row = el("tab-\(title)")

        if !row.waitForExistence(timeout: 5) { for _ in 0..<3 where !row.exists { app.swipeUp(); sleep(1) } }
        for _ in 0..<4 where !row.exists { app.swipeDown(); sleep(1) }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "нет вкладки \(title)")
        if row.frame.maxY > app.frame.height - 120 { app.swipeUp(); sleep(1) }
        row.tap()
        XCTAssertTrue(el("chatTitle").waitForExistence(timeout: 10), "чат не открылся")
        sleep(3)
        print("feedState \(title): \(feed())")
    }

    func feed() -> String { (el("feedState").value as? String) ?? "-" }

    func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)
    }

    func dragSideways(_ name: String) {
        let probe = el("composerField")
        let x0 = probe.frame.minX
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45))
        let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.45))
        a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.4)
        XCTAssertTrue(probe.exists, "\(name): после смахивания влево чат закрылся")
        XCTAssertEqual(probe.frame.minX, x0, accuracy: 2, "\(name): экран уехал вбок (52474)")
    }

    func testList() {
        XCTAssertTrue(el("tab-Проверка разделов: всё готово").waitForExistence(timeout: 20))
        sleep(2)
        shot("01-list")

        let row = el("tab-Выделение текста")
        row.swipeLeft()
        sleep(1)
        shot("02-archive-swipe")
        XCTAssertTrue(app.buttons["Архив"].waitForExistence(timeout: 3), "нет кнопки архива")
    }

    func allowPush() {
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard ask.waitForExistence(timeout: 8) else { return }
        shot("51-push-permission")
        ask.buttons.element(boundBy: ask.buttons.count - 1).tap()
    }

    func hold(_ row: XCUIElement) {
        for secs in [2.0, 3.0, 4.0] {
            row.press(forDuration: secs)
            if !el("chatTitle").waitForExistence(timeout: 3) { return }
            back(); sleep(2)
        }
    }

    func testTabMenu() {
        let title = "Письмо поставщику"
        let row = el("tab-\(title)")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertFalse(row.label.contains("уведомления включены"))
        row.swipeLeft()
        XCTAssertTrue(app.buttons["Включить уведомления"].waitForExistence(timeout: 3), "нет колокольчика рядом с архивом")
        XCTAssertTrue(app.buttons["Архив"].exists, "архив пропал")
        shot("50-swipe-bell")
        app.buttons["Включить уведомления"].tap()
        allowPush()
        sleep(6)
        XCTAssertTrue(row.label.contains("уведомления включены"), "в строке нет колокольчика: \(row.label)")
        shot("52-row-bell")
        XCTAssertTrue(get("/api/log").contains("/notify"), "Мак не узнал про колокольчик")
        app.terminate(); app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 20)); sleep(4)
        XCTAssertTrue(row.label.contains("уведомления включены"), "после перезапуска колокольчик пропал")

        hold(row)
        XCTAssertTrue(app.buttons["Выключить уведомления"].waitForExistence(timeout: 5), "нет меню по долгому нажатию")
        for b in ["Переименовать", "Отметить непрочитанной", "Архивировать"] { XCTAssertTrue(app.buttons[b].exists, "в меню нет «\(b)»") }
        XCTAssertFalse(app.buttons["Остановить агента"].exists, "у свободной вкладки нечего останавливать")
        sleep(1)
        shot("53-menu")
        app.buttons["Отметить непрочитанной"].tap()
        sleep(1)
        XCTAssertTrue(row.label.contains("непрочитано"), "не отметилась непрочитанной: \(row.label)")

        hold(row)
        app.buttons["Выключить уведомления"].tap()
        sleep(6)
        XCTAssertFalse(row.label.contains("уведомления включены"), "колокольчик не выключился")

        hold(row)
        app.buttons["Переименовать"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "нет поля имени")
        XCTAssertEqual(field.value as? String, title, "в поле не прежнее имя")
        sleep(1)
        field.typeText(" и ответ")
        shot("54-rename")
        app.alerts.buttons["Сохранить"].tap()
        XCTAssertTrue(el("tab-\(title) и ответ").waitForExistence(timeout: 5), "имя не сменилось")
        sleep(8)
        XCTAssertTrue(el("tab-\(title) и ответ").exists, "имя вернулось к старому")
        shot("55-renamed")

        let live = el("tab-Проверка разделов: ход идёт")
        hold(live)
        XCTAssertTrue(app.buttons["Остановить агента"].waitForExistence(timeout: 5), "работающего агента не остановить из меню")
        sleep(1)
        shot("56-menu-working")
        app.buttons["Остановить агента"].tap()
        XCTAssertTrue(app.buttons["Остановить"].waitForExistence(timeout: 5), "остановка без вопроса")
        shot("57-stop-question")
    }

    func testPush() {
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let title = "Проверка разделов: всё готово", sid = "b0000000-0000-4000-8000-000000000001"
        for _ in 0..<3 where !app.buttons["Включить уведомления"].exists {
            sleep(3); el("tab-\(title)").swipeLeft(); sleep(1)
        }
        app.buttons["Включить уведомления"].tap()
        allowPush()
        sleep(5)
        app.terminate()
        sleep(2)
        let note = home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Раздел 11 проверен'")).firstMatch
        for _ in 0..<5 where !note.exists {
            _ = get("/push/\(sid)")
            if note.waitForExistence(timeout: 20) { break }
        }
        XCTAssertTrue(note.exists, "уведомления нет на экране")
        sleep(1)
        shot("58-push")
        if !note.exists { _ = get("/push/\(sid)"); XCTAssertTrue(note.waitForExistence(timeout: 20), "второе уведомление не пришло") }
        note.tap()
        XCTAssertTrue(el("chatTitle").waitForExistence(timeout: 25), "нажатие не открыло чат")
        XCTAssertTrue(el("chatTitle").label.contains(title), "открылась не та вкладка: \(el("chatTitle").label)")
        sleep(2)
        shot("59-push-opened")
    }

    func testDoneChat() {
        open("Проверка разделов: всё готово")
        shot("03-chat-done-bottom")

        XCTAssertTrue(el("steps").exists, "шаги хода не свёрнуты")
        XCTAssertFalse(el("toBottom").exists, "кнопка «вниз» видна в самом низу (52467): \(feed())")
        dragSideways("законченный чат")

        for _ in 0..<3 { app.swipeDown(velocity: .fast) }
        sleep(1)
        XCTAssertTrue(el("toBottom").waitForExistence(timeout: 3), "нет кнопки «вниз», когда лента не внизу")
        XCTAssertFalse(el("toMine").exists, "стрелка вверх осталась")
        shot("04-chat-scrolled-up")

        for _ in 0..<25 { app.swipeDown(velocity: .fast) }
        sleep(3)
        XCTAssertFalse(app.buttons["Показать раньше"].exists, "кнопка «Показать раньше» (52467)")
        shot("05-chat-earlier")

        el("toBottom").tap()
        sleep(2)
        XCTAssertFalse(el("toBottom").exists, "«вниз» не довела до конца: \(feed())")

        el("composerField").tap()
        sleep(2)
        print("keyboard: \(app.keyboards.count), \(feed())")
        XCTAssertTrue(el("hideKeyboard").waitForExistence(timeout: 4),
                      "нет кнопки «убрать клавиатуру» (52525): клавиатур \(app.keyboards.count), «вниз» \(el("toBottom").exists), \((el("floatState").value as? String) ?? "-"), \(feed())")
        shot("06-keyboard")
        if el("hideKeyboard").exists { el("hideKeyboard").tap() }
        sleep(1)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "клавиатура не убралась")

        for _ in 0..<2 { app.swipeDown(velocity: .fast) }
        sleep(1)
        el("composerField").tap()
        sleep(2)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "нажатие в поле не открыло клавиатуру")
        XCTAssertTrue(el("hideKeyboard").exists && !el("toBottom").exists, "с клавиатурой кнопка не «опустить клавиатуру»")
        shot("06b-keyboard-scrolled")
        if el("hideKeyboard").exists { el("hideKeyboard").tap() }
        sleep(1)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "кнопка не опустила клавиатуру")
        XCTAssertFalse(el("chatMenu").exists, "в шапке чата осталось троеточие")

        let text = app.textViews.element(boundBy: max(0, app.textViews.count - 2))
        if text.exists {
            text.press(forDuration: 1.0)
            sleep(1)
            shot("07-select-text")
            XCTAssertTrue(app.menuItems.firstMatch.waitForExistence(timeout: 3) || app.buttons["Copy"].exists || app.buttons["Скопировать"].exists,
                          "долгое нажатие не дало выделить текст (52524)")
        }
    }

    func testLiveChat() {
        open("Проверка разделов: ход идёт")
        shot("08-chat-live")
        XCTAssertFalse(el("toBottom").exists, "идущий чат открылся не в самом низу: \(feed())")

        el("composerField").tap()
        XCTAssertTrue(el("modelButton").waitForExistence(timeout: 4), "нет подписи модели")
        let label = el("modelButton").label
        shot("08b-composer-open")
        app.swipeDown(velocity: .fast)
        sleep(1)
        XCTAssertTrue(label.contains("Opus 5.5 xH"), "подпись модели «\(label)», ждали «Opus 5.5 xH» (52527)")

        XCTAssertTrue(el("steps").exists, "нет группы шагов идущего хода")
        dragSideways("идущий чат")
        for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        sleep(1)
        shot("09-chat-live-up")
        shot("10b-thinking")
    }

    func testWholeTextAndPlus() {
        open("Выделение текста")
        shot("15-text")
        let v = (app.textViews["message"].firstMatch.value as? String) ?? ""
        XCTAssertTrue(v.contains("Первый абзац") && v.contains("запускаем проверку") && v.contains("дотянуться ползунок"), "сообщение снова разбито на куски: \(v.prefix(80))")

        let msg = app.textViews["message"].firstMatch, zero = app.coordinate(withNormalizedOffset: .zero)
        let top = max(msg.frame.minY + 10, app.frame.height * 0.2)
        var word: [String] = []
        for dy in [0.0, 14, 28] where word.count != 3 {
            zero.withOffset(CGVector(dx: msg.frame.minX + 40, dy: top + dy)).press(forDuration: 1.0)
            sleep(1)
            word = msg.label.split(separator: " ", maxSplits: 2).map(String.init)
            if word.count == 3, Double(word[0]) == nil { word = [] }
        }
        guard word.count == 3, let x = Double(word[0]), let y = Double(word[1]) else { shot("16-text-selected"); return XCTFail("слово не выделилось: \(msg.label.prefix(60))") }
        zero.withOffset(CGVector(dx: x, dy: y + 4)).press(forDuration: 0.3, thenDragTo: zero.withOffset(CGVector(dx: msg.frame.maxX - 6, dy: msg.frame.maxY + 40)),
                                                         withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(1)
        shot("16-text-selected")
        let got = msg.label
        XCTAssertTrue(got.contains("десятый шаг") && got.contains("5,2 %") && got.contains("дотянуться ползунок"), "ползунок не дотянулся до конца: было «\(word[2])», стало «\(got.suffix(120))»")
        el("newHere").tap()
        XCTAssertTrue(el("repoPicker").waitForExistence(timeout: 5), "«+» не открыл новый чат")
        XCTAssertTrue(el("repoPicker").label.contains("app"), "в новом чате не то репо: \(el("repoPicker").label)")
        shot("17-new-here")
    }

    func testVoiceKept() {
        open("Выделение текста")
        el("mic").tap(); sleep(1); el("recSend").tap()
        shot("18-voice-sending")
        XCTAssertTrue(app.textViews.containing(NSPredicate(format: "value CONTAINS 'Проверка голоса'")).firstMatch.waitForExistence(timeout: 20)
                      || app.staticTexts["Проверка голоса"].exists, "запись не ушла со второго раза")
        XCTAssertFalse(app.alerts.firstMatch.exists, "окно с ошибкой")
        XCTAssertFalse(el("voiceRetry").exists, "отправленная запись осталась")
    }

    func get(_ path: String) -> String {
        let done = expectation(description: path); var out = ""
        URLSession.shared.dataTask(with: URL(string: base + path)!) { d, _, _ in out = String(data: d ?? Data(), encoding: .utf8) ?? ""; done.fulfill() }.resume()
        wait(for: [done], timeout: 15)
        return out
    }
    func gone(_ id: String, _ t: TimeInterval = 10) -> Bool { el(id).waitForNonExistence(timeout: t) }
    func fieldText() -> String { (el("composerField").value as? String) ?? "" }
    func voiceSends() -> Int {
        let log = (try? JSONSerialization.jsonObject(with: Data(get("/api/log").utf8))) as? [String: Any]
        return ((log?["log"] as? [String]) ?? []).filter { $0.contains("/send ") && $0.contains("Проверка голоса") }.count
    }
    func recRow(_ when: String) {
        XCTAssertTrue(el("recCancel").waitForExistence(timeout: 5), "\(when): нет крестика")
        for id in ["recWave", "recPause", "recSend"] { XCTAssertTrue(el(id).exists, "\(when): нет \(id)") }
        XCTAssertFalse(el("stopButton").exists, "\(when): остановка агента рядом с записью")
        XCTAssertFalse(el("mic").exists, "\(when): микрофон остался")
    }

    func testWaiting() {
        let row = el("tab-Статьи для блога")
        XCTAssertFalse(el("tab-Письмо поставщику").label.contains("Waiting"), "свободная выглядит ждущей")
        for _ in 0..<3 where !row.waitForExistence(timeout: 5) { app.swipeUp(); sleep(1) }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "нет ждущей вкладки")
        XCTAssertTrue(row.label.contains("Waiting"), "ждущая выглядит свободной: \(row.label)")
        shot("30-list-waiting")
        open("Статьи для блога")
        XCTAssertTrue(el("tasksBar").label.contains("2 background tasks running"), "в чате не видно ожидания: \(el("tasksBar").label)")
        shot("31-chat-waiting")
        el("tasksBar").tap()
        XCTAssertTrue(app.staticTexts["Сборка сайта и проверка ссылок"].waitForExistence(timeout: 5), "не видно, чего ждёт")
        sleep(1)
        shot("32-chat-waiting-open")
        back()
        open("Письмо поставщику")
        XCTAssertFalse(el("tasksBar").exists, "у свободной вкладки строка ожидания")
    }

    func testPictures() {
        open("Картинки агента")
        shot("40-pictures-closed")
        XCTAssertTrue(thumbs("photo").isEmpty && el("thumb").exists, "в свёрнутой строке нет миниатюры")
        XCTAssertTrue(!shots3().isEmpty && shots3().allSatisfy { $0.contains("&w=160") }, "в свёрнутую строку пришла не маленькая копия")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'chart.png'")).firstMatch.tap()
        let pic = el("feedImage")
        XCTAssertTrue(pic.waitForExistence(timeout: 10), "картинки нет в раскрытом блоке")
        XCTAssertGreaterThan(pic.frame.width, 200, "картинка слишком мелкая")
        sleep(1)
        shot("41-pictures-open")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'closed.png'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Картинка не открылась: closed.png"].waitForExistence(timeout: 10), "о закрытой картинке не сказано")
        shot("42-pictures-refused")
        XCTAssertFalse(shots3().contains { !$0.contains("&w=") }, "в ленту пришла полная картинка")
        pic.tap()
        XCTAssertTrue(app.buttons["Закрыть"].waitForExistence(timeout: 5), "просмотр не открылся")
        sleep(2)
        shot("43-pictures-full")
        XCTAssertTrue(shots3().contains { !$0.contains("&w=") }, "на весь экран открылась не полная картинка")
        app.buttons["Закрыть"].tap()
        XCTAssertTrue(app.buttons["Закрыть"].waitForNonExistence(timeout: 5), "просмотр не закрылся")
        XCTAssertTrue(el("chatTitle").exists, "после просмотра не чат")
    }
    func thumbs(_ part: String) -> [XCUIElement] {
        app.buttons.matching(identifier: "thumb").allElementsBoundByIndex.filter { $0.label.contains(part) }
    }

    func testThumbs() {
        func mine() -> [String] { shots3().filter { $0.contains("000000000010") } }
        open("Много картинок")
        sleep(2)
        shot("60-thumbs")
        let last = app.buttons.matching(NSPredicate(format: "label == 'Миниатюра photo-60.jpg'")).firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 5), "нет миниатюры у последней картинки")
        XCTAssertEqual(last.value as? String, "видна", "миниатюра не загрузилась")
        XCTAssertEqual(last.frame.height, 36, accuracy: 1)
        XCTAssertEqual(thumbs("photo-58.jpg").count, 3, "у шага с пятью картинками не три миниатюры")
        XCTAssertTrue(app.buttons["+2"].exists)
        let n = mine().count
        XCTAssertTrue(n > 0 && n < 40, "загружено \(n) миниатюр: грузятся и строки за экраном")
        func content() -> String { feed().split(separator: " ").first { $0.hasPrefix("content=") }.map(String.init) ?? "" }
        let before = content()
        for _ in 0..<3 { app.swipeDown(velocity: .fast) }
        sleep(3)
        shot("61-thumbs-scrolled")
        XCTAssertGreaterThan(mine().count, n, "после прокрутки новые миниатюры не загрузились")
        XCTAssertEqual(content(), before, "догрузка миниатюр изменила высоту ленты")
        XCTAssertTrue(mine().allSatisfy { $0.contains("&w=160") }, "в ленту пришла не маленькая копия")
        guard let seen = thumbs("photo").first(where: { $0.isHittable && (200..<600).contains($0.frame.midY) }) else { return XCTFail("миниатюр на экране нет") }
        seen.tap()
        XCTAssertTrue(app.buttons["Закрыть"].waitForExistence(timeout: 5), "нажатие на миниатюру не открыло картинку")
        sleep(2)
        shot("62-thumb-full")
        app.buttons["Закрыть"].tap()
        XCTAssertTrue(el("chatTitle").waitForExistence(timeout: 5))
    }

    func frameBox() -> CGRect {
        let img = XCUIScreen.main.screenshot().image.cgImage!
        let w = img.width / 3, h = img.height / 3
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .none
        c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            if px[i] > 200, px[i + 1] < 70, px[i + 2] > 200 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) }
        } }
        return x1 < 0 ? .zero : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    func testWholePicture() {
        let sizes: [(String, CGFloat, CGFloat)] = [("tall", 590, 1280), ("long", 600, 4000), ("wide", 2400, 500), ("small", 40, 40), ("huge", 5000, 7000)]
        app.swipeUp(); sleep(1)
        open("Размеры картинок")
        let screen = app.windows.firstMatch.frame
        var opened = 0, bad: [String] = []
        func want(_ w: CGFloat, _ h: CGFloat) -> CGRect {
            let k = min((screen.width - 24) / w, (screen.height - 24) / h)
            return CGRect(x: (screen.width - w * k) / 2, y: (screen.height - h * k) / 2, width: w * k, height: h * k)
        }
        func check(_ name: String, _ w: CGFloat, _ h: CGFloat, _ how: String) {
            let r = want(w, h)
            var b = CGRect.zero
            for _ in 0..<12 {
                usleep(500_000); b = frameBox()
                if b != .zero { usleep(700_000); b = frameBox(); break }
            }
            opened += 1
            if abs(b.minX - r.minX) > 4 || abs(b.maxX - r.maxX) > 4 || abs(b.minY - r.minY) > 4 || abs(b.maxY - r.maxY) > 4 {
                bad.append("\(name) \(how): \(b.integral), нужно \(r.integral)")
                shot("bad-\(name)-\(bad.count)")
            }
        }
        func close() {
            app.buttons["Закрыть"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Закрыть"].waitForNonExistence(timeout: 5), "просмотр не закрылся")
        }
        func reveal(_ e: XCUIElement) { for _ in 0..<4 where !e.isHittable { app.swipeDown(velocity: .slow); sleep(1) } }
        for (name, w, h) in sizes {
            let link = app.textViews.links["Файл \(name)"].firstMatch
            for n in 1...3 {
                link.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                XCTAssertTrue(app.buttons["Поделиться"].waitForExistence(timeout: 20), "\(name): файл не открылся")
                check(name, w, h, "ссылка \(n)"); close()
            }
        }
        for (name, w, h) in sizes {
            let thumb = app.buttons.matching(NSPredicate(format: "label == %@", "Миниатюра \(name).png")).firstMatch
            reveal(thumb)
            for n in 1...6 {
                thumb.tap()
                XCTAssertTrue(app.buttons["Закрыть"].waitForExistence(timeout: 10), "\(name): просмотр не открылся")
                check(name, w, h, "миниатюра \(n)")
                if n == 1 { shot("120-whole-\(name)") }
                if n == 5 {
                    let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    mid.doubleTap(); sleep(1)
                    let big = frameBox(), r = want(w, h)
                    shot("121-double-\(name)")
                    if big.width >= r.width - 2, big.height >= r.height - 2, big != .zero, abs(big.minY - r.minY) < 2 { bad.append("\(name): двойное касание не приблизило \(big)") }
                    mid.doubleTap(); sleep(1); check(name, w, h, "после двойного касания")
                    el("fullImage").pinch(withScale: 2.5, velocity: 2); sleep(1)
                    shot("122-pinch-\(name)")
                    if frameBox() == b(r) { bad.append("\(name): щипок не приблизил") }
                }
                close()
            }
        }
        func b(_ r: CGRect) -> CGRect { r.integral }
        print("просмотр: открытий \(opened), неверных \(bad.count)")
        XCTAssertTrue(bad.isEmpty, "неверно \(bad.count) из \(opened): " + bad.joined(separator: "; "))
    }
    func shots3() -> [String] {
        let log = (try? JSONSerialization.jsonObject(with: Data(get("/api/log").utf8))) as? [String: Any]
        return ((log?["log"] as? [String]) ?? []).filter { $0.contains("/api/shot") && $0.contains("pos=3") }
    }

    func testRestore() {
        look("dark")
        el("history").tap()
        let shelf = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Место на полке'")).firstMatch
        func onShelf() {
            XCTAssertTrue(shelf.waitForExistence(timeout: 10), "в «Истории» нет закрытого чата")
            shelf.tap()
            XCTAssertTrue(el("unarchive").waitForExistence(timeout: 10), "нет кнопки «Вернуть» у места из архива")
            XCTAssertEqual(el("archivedText").label, "Рабочее место в архиве")
        }
        onShelf()
        XCTAssertTrue(app.staticTexts["ждёт: рабочее место в архиве"].exists, "сообщение не говорит про архив")
        XCTAssertFalse(app.staticTexts["в очереди Кондуктора"].exists)
        sleep(2); shot("88-place-dark"); look("light"); shot("89-place-light"); look("dark")

        let said = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Раздел 1 проверен'")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 5), "переписки нет")
        el("unarchive").tap()
        XCTAssertTrue(el("restoring").waitForExistence(timeout: 2), "не видно, что возвращается")
        XCTAssertTrue(el("archivedText").label.contains("Возвращаю"))
        shot("89a-place-returning")
        XCTAssertTrue(el("unarchive").waitForExistence(timeout: 10), "нет повтора")
        XCTAssertEqual(el("archivedText").label, "Не вернулось: Кондуктор не успел создать рабочее место")
        shot("89b-place-failed")
        el("unarchive").tap()
        var kept = true
        let until = Date().addingTimeInterval(20)
        while Date() < until, !el("composerField").exists { kept = kept && said.exists && el("chatTitle").exists }
        XCTAssertTrue(el("composerField").exists, "поле ввода не появилось на том же экране")
        XCTAssertTrue(kept && said.exists, "переписка пропадала с экрана")
        XCTAssertFalse(el("archivedText").exists)
        XCTAssertTrue((el("composerField").value as? String ?? "").contains("Продолжи с того же места"), "неотправленное не попало в черновик")
        sleep(1); shot("89c-place-back-dark"); look("light"); shot("89d-place-back-light"); look("dark")
        el("composerField").tap(); sleep(1)
        el("composerField").typeText(" и дальше")
        el("sendButton").tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Помню раздел 1'")).firstMatch.waitForExistence(timeout: 15), "ответа из живого чата нет")
        XCTAssertTrue(get("/api/log").contains("POST /api/tabs/b0000000-0000-4000-8000-000000000017/send"), "сообщение ушло не в живой чат")
        sleep(1); shot("89e-place-sent")
        back()
        app.terminate(); app.launch()
        XCTAssertTrue(el("history").waitForExistence(timeout: 20)); el("history").tap()
        XCTAssertTrue(shelf.waitForExistence(timeout: 10)); shelf.tap()
        XCTAssertTrue(el("composerField").waitForExistence(timeout: 15), "прежний чат не перешёл в продолжение")
        XCTAssertEqual(get("/api/log").components(separatedBy: "/unarchive").count - 1, 2, "лишний возврат")
        back()
        let old = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Старая задача'")).firstMatch
        XCTAssertTrue(old.waitForExistence(timeout: 10))
        old.tap()
        XCTAssertTrue(el("unarchive").waitForExistence(timeout: 10), "нет кнопки «Вернуть»")
        XCTAssertEqual(el("archivedText").label, "Чат закрыт")
        sleep(2)
        shot("90-archived-dark")
        look("light"); shot("91-archived-light")
        el("unarchive").tap()
        XCTAssertTrue(app.alerts["Вернуть в новую ветку?"].waitForExistence(timeout: 10), "нет вопроса про ветку")
        sleep(1); shot("92-new-branch")
        app.alerts.buttons["Вернуть"].tap()
        XCTAssertTrue(el("composerField").waitForExistence(timeout: 15), "поле ввода не вернулось")
        XCTAssertFalse(el("unarchive").exists, "строка про архив осталась")
        XCTAssertTrue(app.buttons["Продолжить очередь"].waitForExistence(timeout: 8))
        sleep(2); XCTAssertFalse(el("toBottom").exists, "после возврата лента не в самом низу")
        shot("93-restored-light")
        look("dark"); shot("94-restored-dark"); look("light")
    }

    func testFiles() {
        let msg = app.textViews["message"].firstMatch
        func tapLink(_ name: String) {
            let link = msg.links[name].firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 5), "нет ссылки «\(name)»")
            link.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        func viewer(_ name: String, _ snap: String) {
            let y = msg.frame.minY
            tapLink(name)
            let until = Date().addingTimeInterval(40)
            while Date() < until, el("composerField").isHittable || el("fileStatus").exists { usleep(300_000) }
            XCTAssertFalse(el("composerField").isHittable, "\(name): просмотр не открылся")
            XCTAssertFalse(app.buttons["Открыть файл"].exists, "\(name): остался экран с кнопкой")
            sleep(name.contains("Word") ? 12 : 4)
            shot(snap)
            XCTAssertTrue(el("QLOverlayDefaultActionButtonAccessibilityIdentifier").exists || el("shareImage").exists, "\(name): нет «Поделиться»")
            print("просмотр \(name): " + app.buttons.allElementsBoundByIndex.map { "\($0.label)|\($0.identifier)" }.joined(separator: "; "))
            let close = ["QLOverlayDoneButtonAccessibilityIdentifier", "Закрыть"].map { app.buttons[$0].firstMatch }.first { $0.exists && $0.isHittable }
            if let close { close.tap() } else { XCTFail("\(name): нет крестика") }
            sleep(2)
            XCTAssertTrue(el("chatTitle").exists && el("composerField").isHittable, "\(name): крестик не вернул в чат")
            XCTAssertEqual(msg.frame.minY, y, accuracy: 2, "\(name): лента уехала")
        }
        look("light")
        app.swipeUp(); sleep(1)
        open("Файлы по ссылкам")
        shot("70-files-chat")
        viewer("Договор PDF", "71-pdf-light")
        tapLink("Договор Word")
        XCTAssertTrue(el("fileStatus").waitForExistence(timeout: 5), "не видно хода загрузки")
        sleep(3)
        shot("72-loading-light")
        XCTAssertTrue(el("fileStatus").label.contains("%"), "нет доли: \(el("fileStatus").label)")
        el("fileClose").tap()
        XCTAssertTrue(gone("fileStatus", 3), "загрузка не отменилась")
        sleep(8)
        XCTAssertTrue(el("composerField").isHittable, "отменённый файл всё равно открылся")
        viewer("Договор Word", "73-docx-light")
        viewer("Снимок", "74-image-light")
        tapLink("Заметки")
        XCTAssertTrue(app.navigationBars["notes.txt"].waitForExistence(timeout: 8), "текст открывается не как раньше")
        shot("75-text"); back()

        look("dark")
        viewer("Договор PDF", "76-pdf-dark")
        viewer("Договор Word", "77-docx-dark")
        viewer("Снимок", "78-image-dark")
        tapLink("Пропавший PDF")
        XCTAssertTrue(el("fileRetry").waitForExistence(timeout: 10), "нет повтора")
        XCTAssertTrue(el("fileStatus").label.contains("Файла нет"), "непонятная причина: \(el("fileStatus").label)")
        shot("79-error-dark")
        el("fileRetry").tap()
        XCTAssertTrue(gone("fileStatus", 15), "повтор не открыл файл")
        sleep(4); shot("80-retry-dark")
        app.terminate(); app.launch()
        app.swipeUp(); sleep(1)
        open("Файлы по ссылкам")
        tapLink("Неизвестный вид")
        XCTAssertTrue(el("fileRetry").waitForExistence(timeout: 15), "неизвестный вид: нет фразы")
        XCTAssertTrue(el("fileStatus").label.contains("не умеет"), el("fileStatus").label)
        shot("81-unknown-dark")
        XCTAssertTrue(el("chatTitle").exists, "под файлом остался лишний экран")
        look("light")
    }

    func testThinking() {
        open("Выгрузка отчёта")
        let row = el("thinking"), words = NSPredicate(format: "value CONTAINS 'which format the report'")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "нет строки Thinking")
        XCTAssertFalse(app.textViews.containing(words).firstMatch.exists || app.textViews.matching(words).firstMatch.exists, "текст размышления показан сразу")
        XCTAssertEqual(row.frame.minX, el("step").frame.minX, accuracy: 1, "отступ не как у соседнего шага")
        XCTAssertEqual(row.frame.height, el("step").frame.height, accuracy: 3, "высота не как у соседнего шага")
        XCTAssertTrue(row.label.contains("I need to find out which format"), "в свёрнутой строке нет начала мысли: \(row.label)")
        shot("47-thinking-closed")
        row.tap()
        XCTAssertTrue(app.textViews.matching(words).firstMatch.waitForExistence(timeout: 5), "по нажатию текст не открылся")
        sleep(1)
        shot("48-thinking-open")
        row.tap()
        XCTAssertTrue(app.textViews.matching(words).firstMatch.waitForNonExistence(timeout: 5), "второе нажатие не свернуло")
        back()
        open("Проверка разделов: ход идёт")
        shot("49-thinking-live")
    }

    func testRussianThinking() {
        func seen(_ part: String) -> Bool { app.textViews.matching(NSPredicate(format: "value CONTAINS %@", part)).firstMatch.exists }
        func row(_ part: String) -> XCUIElement { app.buttons.matching(identifier: "thinking").matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
        func y() -> String { feed().split(separator: " ").first { $0.hasPrefix("y=") }.map(String.init) ?? "" }
        look("light")
        app.swipeUp(); sleep(1)
        open("Мысли агента")
        shot("100-think-live-light")
        XCTAssertTrue(seen("Сначала смотрю, как это устроено"), "русская мысль свёрнута")
        XCTAssertTrue(seen("Проверяю `server.py` и git status"), "русская мысль с командами свёрнута")
        XCTAssertFalse(seen("First I check how it works"), "английская мысль раскрыта")
        row("Сначала смотрю").tap(); sleep(1)
        XCTAssertFalse(seen("Сначала смотрю, как это устроено"), "не свернулась")
        row("First I check").tap(); sleep(1)
        XCTAssertTrue(seen("First I check how it works"), "английская не раскрылась")
        row("First I check").tap(); sleep(1)
        XCTAssertTrue(feed().contains("atBottom=true"))
        _ = get("/think/ru"); sleep(5)
        XCTAssertTrue(seen("Новая мысль по-русски"), "новая мысль свёрнута")
        XCTAssertTrue(feed().contains("atBottom=true"), "внизу: лента отстала от нового: \(feed())")
        XCTAssertFalse(seen("Сначала смотрю, как это устроено"), "свёрнутая раскрылась от нового")
        shot("101-think-more-light")
        app.swipeDown(); sleep(2)
        let was = y()
        XCTAssertTrue(feed().contains("atBottom=false"), "лента не ушла вверх: \(feed())")
        _ = get("/think/ru"); sleep(5)
        XCTAssertEqual(y(), was, "лента дёрнулась от новой мысли")
        back(); look("dark"); app.swipeUp(); sleep(1)
        open("Мысли агента")
        shot("102-think-live-dark")
        XCTAssertFalse(seen("Сначала смотрю, как это устроено"), "свёрнутая раскрылась при новом открытии")
        _ = get("/think/end"); sleep(5)
        shot("103-think-done-dark")
        if !el("steps").exists { app.swipeDown(); sleep(1) }
        app.buttons.matching(identifier: "steps").allElementsBoundByIndex.last?.tap(); sleep(2)
        app.swipeUp(); sleep(1)
        shot("104-think-steps-dark")
        XCTAssertTrue(seen("Новая мысль по-русски"), "после конца хода русская мысль свёрнута")
        XCTAssertFalse(seen("Сначала смотрю, как это устроено"), "свёрнутая раскрылась после конца хода")
        XCTAssertFalse(seen("First I check how it works"), "английская раскрылась после конца хода")
        app.terminate(); app.launch(); app.swipeUp(); sleep(1)
        open("Мысли агента")
        for _ in 0..<4 where !seen("Готовая мысль по-русски") { app.swipeDown(); sleep(1) }
        XCTAssertTrue(seen("Готовая мысль по-русски"), "в законченном ходе мысль свёрнута")
        shot("105-think-old-dark"); look("light"); shot("106-think-old-light")
    }

    func testUnread() {
        let row = el("tab-Широкие таблицы")
        for theme in ["dark", "light"] {
            look(theme)
            XCTAssertTrue(row.waitForExistence(timeout: 20))
            XCTAssertTrue(row.label.contains("непрочитано"), "нет знака: \(row.label)")
            XCTAssertFalse(el("tab-Картинки агента").label.contains("непрочитано"))
            shot("110-unread-\(theme)")
            app.swipeUp(); sleep(1); shot("110-unread-\(theme)-2"); app.swipeDown(); app.swipeDown(); sleep(1)
        }
        row.tap()
        XCTAssertTrue(el("chatTitle").waitForExistence(timeout: 10)); sleep(3); back(); sleep(2)
        XCTAssertFalse(row.label.contains("непрочитано"), "после открытия знак не погас: \(row.label)")
        shot("111-read-light"); look("dark"); shot("112-read-dark")
        app.terminate(); app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 20)); sleep(3)
        XCTAssertFalse(row.label.contains("непрочитано"), "после перезапуска снова непрочитано")
    }

    func testOutbox() {
        func net(_ m: String) -> [String: [String]] { (try? JSONSerialization.jsonObject(with: Data(get("/net/" + m).utf8))) as? [String: [String]] ?? [:] }
        func say(_ t: String) {
            el("composerField").tap(); el("composerField").typeText(t)
            el("sendButton").tap()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch.waitForExistence(timeout: 5) || app.textViews.matching(NSPredicate(format: "value CONTAINS %@", t)).firstMatch.exists, "нет в ленте: \(t)")
        }
        func note(_ t: String, _ secs: TimeInterval = 15) -> Bool { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch.waitForExistence(timeout: secs) }
        func calm(_ when: String) { XCTAssertFalse(app.alerts.firstMatch.exists, "\(when): окно с ошибкой"); XCTAssertFalse(fieldText().contains("сообщение"), "\(when): текст вернулся в поле") }
        func got(_ want: [String], _ when: String) {
            for _ in 0..<30 where net("got")["got"] != want { sleep(1) }
            XCTAssertEqual(net("got")["got"], want, when)
        }
        open("Картинки агента")
        _ = net("fail")
        say("сообщение раз")
        XCTAssertTrue(note("уйдёт само"), "сбой Мака: нет пометки"); calm("сбой Мака")
        _ = net("off")
        say("сообщение два")
        sleep(3); calm("нет связи"); shot("120-no-link")
        app.terminate()
        _ = net("hold")
        app.launch()
        XCTAssertTrue(el("tab-Картинки агента").waitForExistence(timeout: 30))
        open("Картинки агента")
        XCTAssertTrue(note("ждёт доставки"), "принятое Маком не помечено")
        XCTAssertEqual(net("got")["held"], ["сообщение раз", "сообщение два"], "после перезапуска не по порядку или дважды")
        shot("121-waiting"); look("light"); shot("122-waiting-light"); look("dark")
        say("сообщение три")
        sleep(4)
        app.buttons.matching(identifier: "cancelSend").allElementsBoundByIndex.last?.tap()
        sleep(3)
        XCTAssertEqual(fieldText(), "сообщение три", "снятое не вернулось в поле")
        XCTAssertEqual(net("got")["held"], ["сообщение раз", "сообщение два"], "снятое осталось на Маке")
        shot("123-cancelled")
        _ = net("ok")
        got(["сообщение раз", "сообщение два"], "доставлено не всё или не по порядку")
        XCTAssertTrue(app.staticTexts["ждёт доставки: Кондуктор не отвечает"].waitForNonExistence(timeout: 10), "пометка осталась")
        shot("124-delivered")

        _ = net("off")
        el("sendButton").tap(); sleep(2)
        XCUIDevice.shared.press(.home); sleep(4)
        _ = net("ok")
        got(["сообщение раз", "сообщение два", "сообщение три"], "свёрнутое приложение не дослало")
        app.activate(); sleep(5)
        got(["сообщение раз", "сообщение два", "сообщение три"], "вернулись, и ушло второй раз")
        calm("досылка"); shot("125-back")

        let first = ["сообщение раз", "сообщение два", "сообщение три"], photo = "@⟦camera.jpg⟧(.context%2Fcamera.jpg)"
        _ = net("hold")
        say("да"); sleep(1); say("да"); sleep(6)
        XCTAssertEqual(net("got")["held"], ["да", "да"], "одинаковые: на Маке не оба")
        shot("126-same-twice")
        _ = net("ok")
        got(first + ["да", "да"], "одинаковые дошли не оба")

        _ = get("/voice/fast"); defer { _ = get("/voice/fail") }
        _ = net("off")
        el("plusMenu").tap(); app.buttons["Снять камерой"].tap(); sleep(2)
        el("composerField").tap(); el("composerField").typeText("глянь"); el("sendButton").tap()
        el("mic").tap(); sleep(1); el("recSend").tap(); sleep(3)
        XCTAssertFalse(app.alerts.firstMatch.exists, "фото и голос без связи: окно с ошибкой")
        shot("127-photo-voice-off")
        app.terminate(); _ = net("ok"); app.launch()
        let all = first + ["да", "да", "глянь " + photo, "Проверка голоса"]
        got(all, "фото и голос после закрытия не дошли")

        open("Картинки агента")
        _ = net("off")
        el("plusMenu").tap(); app.buttons["Снять камерой"].tap(); sleep(2)
        el("composerField").tap(); el("composerField").typeText("снимок"); el("sendButton").tap()
        XCTAssertTrue(note("уйдёт само"), "нет пометки без связи")
        app.buttons.matching(identifier: "cancelSend").allElementsBoundByIndex.last?.tap(); sleep(2)
        XCTAssertEqual(fieldText(), "снимок", "снятое не вернулось в поле")
        XCTAssertTrue(app.buttons["Убрать"].exists, "снятое фото не вернулось")
        shot("128-photo-back")
        _ = net("ok"); sleep(12)
        got(all, "отменённое ушло")
        el("sendButton").tap()
        got(all + ["снимок " + photo], "возвращённое не отправилось")
        calm("в конце"); shot("129-end")
    }

    func testTables() {
        func pass(_ tag: String) {
            open("Широкие таблицы")
            func cell(_ s: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch }
            for i in 0..<14 {
                shot("60-tables-\(tag)-\(String(format: "%02d", i))")
                if i > 0, cell("Сводка").exists, cell("north-harbor-crew").isHittable { break }
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.3))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.75)), withVelocity: .default, thenHoldForDuration: 0.3)
                sleep(1)
            }
            let long = cell("Выложить ещё 6 языков"), short = cell("Ничего")
            XCTAssertTrue(long.exists && short.exists, "\(tag): таблицы нет на экране")
            XCTAssertGreaterThan(long.frame.height, short.frame.height * 2.5, "\(tag): длинная ячейка обрезана: \(long.frame) и \(short.frame)")
            XCTAssertLessThanOrEqual(long.frame.maxX, app.frame.maxX, "\(tag): таблица шире экрана")
        }
        pass("usual")
        back()
        open("Выбор плана")
        XCTAssertTrue(el("askOption-1").waitForExistence(timeout: 10), "нет карточки вопроса")
        shot("61-long-ask")
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Workspaces"].waitForExistence(timeout: 30), "главная не открылась")
        pass("big")
    }

    func testPullUp() {
        open("Проверка разделов: всё готово")
        func drag(_ from: Double, _ to: Double) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: from))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: to)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(feed().contains("pulls=0") && feed().contains("atBottom=true"), "чат открылся не внизу: \(feed())")
        func num(_ s: String) -> Double { Double(s.dropFirst(2)) ?? -1 }
        func y() -> String { feed().split(separator: " ").first.map(String.init) ?? "" }
        let y0 = y()
        drag(0.6, 0.52); sleep(1)
        XCTAssertTrue(feed().contains("pulls=0"), "обновилось от короткого движения: \(feed())")
        drag(0.65, 0.2)
        XCTAssertTrue(el("pullBadge").waitForExistence(timeout: 3), "кружка нет: \(feed())")
        shot("50-pull-refreshing")
        XCTAssertLessThan(el("pullBadge").frame.maxY, el("composerField").frame.minY, "кружок не над полем ввода")
        sleep(6)
        XCTAssertTrue(feed().contains("pulls=1"), "обновлений не одно: \(feed())")
        XCTAssertEqual(num(y()), num(y0), accuracy: 20, "лента сдвинулась")
        XCTAssertFalse(el("toBottom").exists, "после обновления видна стрелка вниз")
        shot("51-pull-done")
        drag(0.3, 0.7); drag(0.7, 0.4); sleep(1)
        XCTAssertTrue(feed().contains("pulls=1"), "обновилось не из самого низа: \(feed())")
    }

    func testModelSheet() {
        open("Проверка разделов: всё готово")
        el("composerField").tap()
        XCTAssertTrue(el("modelButton").waitForExistence(timeout: 5), "нет подписи модели")
        el("modelButton").tap()
        XCTAssertTrue(el("effortSlider").waitForExistence(timeout: 10), "нет ползунка силы")
        sleep(2)
        shot("46-model-sheet")
        XCTAssertLessThan(el("effortSlider").frame.maxY, app.staticTexts["Fable 5.2"].firstMatch.frame.minY, "сила не над списком моделей")
    }

    func testUpdate() {
        XCTAssertFalse(el("appUpdate").exists, "свежая сборка просит обновиться")
        shot("44-list-fresh")
        _ = get("/build/999")
        defer { _ = get("/build/0") }
        XCTAssertTrue(el("appUpdate").waitForExistence(timeout: 15), "попап не вылез")
        XCTAssertTrue(soon { el("appUpdate").isHittable }, "кнопка попапа не нажимается")
        XCTAssertTrue(app.staticTexts["Вышло обновление"].exists && app.staticTexts["Сборка 999"].exists, "не видно, какая сборка")
        sleep(1)
        shot("45-update-popup")
        XCTAssertTrue(get("/api/log").range(of: #"/api/tabs build=\d+"#, options: .regularExpression) != nil, "номер сборки не ушёл на Мак")
        el("appUpdateLater").tap()
        XCTAssertTrue(gone("appUpdate", 5), "крестик не убрал попап")
        sleep(5)
        XCTAssertFalse(el("appUpdate").exists, "попап вылез снова без нового захода")
        open("Проверка разделов: всё готово")
        XCUIDevice.shared.press(.home); sleep(2); app.activate()
        XCTAssertTrue(el("appUpdate").waitForExistence(timeout: 15), "при новом заходе попапа нет")
        sleep(1)
        shot("45b-update-popup-chat")
        el("appUpdateLater").tap()
        XCTAssertTrue(gone("appUpdate", 5))
        el("mic").tap()
        XCTAssertTrue(el("recCancel").waitForExistence(timeout: 5))
        _ = get("/build/1000"); sleep(6)
        XCTAssertFalse(el("appUpdate").exists, "попап закрыл запись голоса")
        el("recCancel").tap()
        XCTAssertTrue(el("appUpdate").waitForExistence(timeout: 10), "после записи попап не вылез")
        _ = get("/build/1")
        XCTAssertTrue(gone("appUpdate", 15), "попап остался у той же сборки")
    }

    func testVoiceRow() {
        _ = get("/voice/slow")
        defer { _ = get("/voice/fail") }
        let before = voiceSends()
        open("Проверка разделов: ход идёт")
        XCTAssertTrue(el("stopButton").exists, "агент работает, а остановки нет")
        shot("20-voice-before")

        el("mic").tap(); recRow("пустое поле"); sleep(2)
        shot("21-voice-recording")
        el("recCancel").tap()
        XCTAssertTrue(gone("recCancel"), "крестик не убрал запись")
        XCTAssertTrue(el("stopButton").waitForExistence(timeout: 5), "после отмены нет остановки агента")
        shot("22-voice-cancelled")

        el("mic").tap(); recRow("перед стрелкой"); sleep(1)
        el("recSend").tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'голосовое'")).firstMatch.waitForExistence(timeout: 7)
                      || app.textViews.matching(NSPredicate(format: "value CONTAINS 'голосовое'")).firstMatch.exists, "голосового нет в ленте, пока распознаётся")
        shot("23-voice-sending")
        XCTAssertTrue(el("stopButton").waitForExistence(timeout: 5), "после отправки нет остановки агента")
        for _ in 0..<40 where voiceSends() - before < 1 { usleep(500_000) }
        sleep(2)
        shot("24-voice-sent")
        XCTAssertEqual(voiceSends() - before, 1, "стрелка отправила не один раз")

        el("mic").tap(); recRow("перед паузой и стрелкой"); sleep(1)
        el("recPause").tap()
        XCTAssertTrue(el("sendButton").waitForExistence(timeout: 3), "нет стрелки после паузы")
        el("sendButton").tap()
        XCTAssertTrue(gone("sendButton", 5), "поле не освободилось после паузы и стрелки")
        for _ in 0..<40 where voiceSends() - before < 2 { usleep(500_000) }
        sleep(2)
        XCTAssertEqual(voiceSends() - before, 2, "стрелка во время распознавания отправила не один раз")

        el("composerField").tap()
        el("composerField").typeText("Draft")
        el("mic").tap(); recRow("с текстом"); sleep(1)
        shot("25-voice-with-text")
        el("recCancel").tap()
        XCTAssertTrue(gone("recCancel"), "крестик не убрал запись")
        XCTAssertEqual(fieldText(), "Draft", "крестик тронул набранный текст")
        el("mic").tap(); recRow("второй раз с текстом"); sleep(1)
        el("recPause").tap()
        shot("26-voice-hearing")
        let end = Date().addingTimeInterval(20)
        while !fieldText().contains("Проверка голоса"), Date() < end { usleep(300_000) }
        XCTAssertEqual(fieldText(), "Draft Проверка голоса", "пауза не положила текст в поле")
        shot("27-voice-paused")
        XCTAssertEqual(voiceSends() - before, 2, "пауза отправила сообщение сама")

        el("composerField").typeText(" more")
        el("mic").tap(); recRow("дополнение"); sleep(1)
        XCTAssertTrue(el("recSend").isEnabled, "во время записи стрелка погашена")
        shot("27b-voice-adding")
        el("recSend").tap()
        let sent = Date().addingTimeInterval(20)
        while voiceSends() - before < 3, Date() < sent { usleep(300_000) }
        sleep(1)
        XCTAssertEqual(voiceSends() - before, 3, "дополненное ушло не одним сообщением")
        XCTAssertTrue(get("/api/log").contains("Draft Проверка голоса more Проверка голоса"), "ушло не всё, что было в поле")
        shot("27c-voice-sent-all")
        el("composerField").tap()
        el("composerField").typeText("x")

        el("composerField").typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30))
        XCTAssertTrue(el("stopButton").waitForExistence(timeout: 5), "после записи нет остановки агента")
        shot("28-voice-after")
    }

    func newSends() -> [String] {
        let log = (try? JSONSerialization.jsonObject(with: Data(get("/api/log").utf8))) as? [String: Any]
        return ((log?["log"] as? [String]) ?? []).filter { $0.hasPrefix("POST /api/new") && $0.contains("Проверка голоса") }
    }
    func waitField(_ text: String, _ t: TimeInterval = 25) {
        let end = Date().addingTimeInterval(t)
        while fieldText() != text, Date() < end { usleep(300_000) }
        XCTAssertEqual(fieldText(), text, "пауза не положила текст в поле")
    }

    func testVoicePause() {
        _ = get("/voice/fast")
        defer { _ = get("/voice/fail") }
        let before = voiceSends(), news = newSends().count
        open("Проверка разделов: ход идёт")
        el("mic").tap(); recRow("пауза двойным нажатием"); sleep(1)
        shot("60-pause-recording")
        let f = el("recPause").frame, place = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY))
        place.doubleTap()
        sleep(2)
        shot("61-pause-double")
        XCTAssertEqual(voiceSends(), before, "пауза отправила сообщение")
        XCTAssertFalse(el("recCancel").exists, "второе нажатие на паузу начало новую запись")
        waitField("Проверка голоса")
        place.tap()
        sleep(2)
        shot("61b-pause-place")
        XCTAssertEqual(voiceSends(), before, "нажатие на место паузы отправило сообщение")
        if el("recCancel").exists { el("recCancel").tap(); XCTAssertTrue(gone("recCancel")) }
        XCTAssertTrue(el("sendButton").isEnabled, "стрелка погашена")
        el("sendButton").tap()
        sleep(3)
        XCTAssertEqual(voiceSends() - before, 1, "стрелка отправила не один раз")
        back()
        _ = get("/voice/slow")
        el("newChat").tap()
        XCTAssertTrue(el("repoPicker").waitForExistence(timeout: 10), "нет выбора репо")
        el("mic").tap(); recRow("новый чат, длинная запись"); sleep(40)
        shot("62-pause-long")
        el("recPause").tap()
        XCTAssertTrue(el("sendButton").waitForExistence(timeout: 3) && el("sendButton").isEnabled, "стрелка погашена, пока голос распознаётся")
        shot("63-pause-hearing")
        waitField("Проверка голоса")
        sleep(2)
        el("mic").tap(); recRow("дополнение в новом чате"); sleep(1)
        el("recPause").tap()
        waitField("Проверка голоса Проверка голоса")
        XCTAssertEqual(newSends().count, news, "пауза завела новый чат")
        XCTAssertTrue(el("sendButton").isEnabled, "стрелка погашена")
        shot("64-pause-new-chat")
        el("sendButton").tap()
        sleep(3)
        XCTAssertEqual(newSends().count - news, 1, "стрелка отправила не один раз")
        XCTAssertTrue(newSends().last?.contains("Проверка голоса Проверка голоса") == true, "ушло не всё, что было в поле")
    }

    func look(_ name: String) {
        let done = expectation(description: name)
        URLSession.shared.dataTask(with: URLRequest(url: URL(string: base + "/look/" + name)!, timeoutInterval: 170)) { d, _, _ in
            XCTAssertTrue(String(data: d ?? Data(), encoding: .utf8)?.contains("\"ok\": true") == true, "тема не переключилась")
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 180)
        sleep(2)
    }

    func soon(_ t: TimeInterval = 20, _ ok: () -> Bool) -> Bool {
        let end = Date.now.addingTimeInterval(t)
        while !ok() { if Date.now > end { return false }; usleep(500_000) }
        return true
    }

    func bright(_ x: Double, _ y: Double) -> Double {
        let img = XCUIScreen.main.screenshot().image.cgImage!
        var px = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = Double(img.width), h = Double(img.height)
        c.draw(img, in: CGRect(x: -x * w, y: -(1 - y) * h, width: w, height: h))
        return Double(Int(px[0]) + Int(px[1]) + Int(px[2])) / 765
    }

    func testLight() {
        look("light")
        shot("20-list-light")
        open("Проверка разделов: ход идёт"); shot("21-live-light"); back()
        open("Выгрузка отчёта"); shot("22-ask-light"); back()
        open("Выделение текста"); shot("23-text-light")
        XCTAssertGreaterThan(bright(0.01, 0.5), 0.8, "светлая: фон тёмный")
        look("dark")
        _ = soon { bright(0.01, 0.5) < 0.3 }
        shot("24-text-switched-dark")
        XCTAssertLessThan(bright(0.01, 0.5), 0.3, "тёмная на ходу: фон светлый")
        XCTAssertLessThan(bright(0.7, 0.928), 0.45, "тёмная на ходу: поле ввода светлое")
        back(); shot("25-list-switched-dark")
        open("Проверка разделов: ход идёт"); shot("26-live-dark"); back()
        open("Выделение текста")
        look("light")
        _ = soon { bright(0.01, 0.5) > 0.8 }
        shot("27-text-switched-light")
        XCTAssertGreaterThan(bright(0.01, 0.5), 0.8, "светлая на ходу: фон тёмный")
        XCTAssertGreaterThan(bright(0.7, 0.928), 0.7, "светлая на ходу: поле ввода тёмное")
    }

    func testAsk() {
        open("Выгрузка отчёта")
        XCTAssertTrue(el("askOption-1").waitForExistence(timeout: 10), "нет карточки вопроса")

        XCTAssertTrue(el("askOption-3").isHittable, "третий вариант не виден, карточка слишком крупная (52528)")
        shot("11-ask")
        el("askOption-1").tap()
        sleep(1)
        shot("12-ask-picked")
    }

    func testNewCreates() {
        el("newChat").tap()
        XCTAssertTrue(el("repoPicker").waitForExistence(timeout: 10), "нет выбора репо")
        el("composerField").tap()
        app.typeText("proverka")
        el("sendButton").tap()
        let creating = app.staticTexts["Мак принял, создаётся рабочее место…"]
        XCTAssertTrue(creating.waitForExistence(timeout: 5), "не видно, что место создаётся")
        shot("19-new-creating")
        XCTAssertTrue(app.staticTexts["нет связи с Маком, уйдёт само"].waitForExistence(timeout: 12), "о пропавшем ответе не сказано")
        XCTAssertTrue(el("chatTitle").waitForExistence(timeout: 25), "чат не открылся сам")
        shot("19b-new-opened")
    }

    func testNewChat() {
        el("newChat").tap()
        XCTAssertTrue(el("repoPicker").waitForExistence(timeout: 10), "нет выбора репо")
        sleep(2)
        shot("13-new-chat")
        XCTAssertTrue(el("plusMenu").exists && el("plusMenu").isEnabled, "плюсик в новом чате не нажимается")
        el("repoPicker").tap()
        sleep(1)
        shot("14-repo-menu")

        XCTAssertTrue(app.buttons["site"].firstMatch.exists && app.buttons["app"].firstMatch.exists, "в меню нет репо site и app")
        XCTAssertFalse(app.buttons["Список задач на неделю"].firstMatch.exists, "в меню рабочие места вместо репо (52519)")
        let leads = app.buttons.matching(identifier: "app")
        leads.element(boundBy: leads.count - 1).tap()
        sleep(1)
        let label = el("modelButton").label
        XCTAssertTrue(label.range(of: #"^\S.* (Min|L|M|H|xH|Max|Ultra)$"#, options: .regularExpression) != nil, "подпись модели «\(label)» без силы (52527)")
    }

    func testComputers() {
        let pick = { (label: String) in self.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT identifier IN %@", label, ["computerPicker", "listComputer"])).allElementsBoundByIndex.last! }
        _ = get("/pcs/new")
        app.terminate(); app.launch()
        XCTAssertTrue(el("newChat").waitForExistence(timeout: 20)); sleep(6)
        el("newChat").tap()
        XCTAssertTrue(el("computerPicker").waitForExistence(timeout: 10), "нет выбора компьютера")
        if app.buttons["Continue"].waitForExistence(timeout: 3) { app.buttons["Continue"].tap() }
        el("computerPicker").tap()
        sleep(1)
        shot("59-computer-not-linked")
        XCTAssertFalse(pick("Mac mini Анна").isEnabled, "неподключённый компьютер можно выбрать")
        XCTAssertTrue(pick("MacBook Air Олег").isEnabled, "главный не выбирается")

        _ = get("/pcs/on")
        app.terminate(); app.launch()
        XCTAssertTrue(el("tab-Выделение текста").waitForExistence(timeout: 20), "нет чатов главного")
        sleep(6)
        XCTAssertFalse(el("tab-Счёт строк").exists, "чат второго компьютера в главном списке")
        XCTAssertTrue(el("listComputer").label.contains("MacBook Air Олег"), "в списке стоит не главный: \(el("listComputer").label)")
        shot("59b-list-main")
        el("listComputer").tap()
        sleep(1)
        shot("59c-list-computer-menu")
        pick("Mac mini Анна").tap()
        XCTAssertTrue(el("tab-Счёт строк").waitForExistence(timeout: 10), "чаты второго не открылись через выбор")
        XCTAssertFalse(el("tab-Выделение текста").exists, "вместе с чатами второго остались чаты главного")
        XCTAssertTrue(el("tab-Счёт строк").label.contains("Mac mini Анна"), "у чата нет подписи компьютера: \(el("tab-Счёт строк").label)")
        shot("60-list-computers")
        el("history").tap()
        XCTAssertTrue(app.staticTexts["Прошлый счёт"].waitForExistence(timeout: 10), "в «Истории» не выбранный компьютер")
        back()
        el("newChat").tap()
        XCTAssertTrue(el("computerPicker").waitForExistence(timeout: 10), "нет выбора компьютера")
        if app.buttons["Continue"].waitForExistence(timeout: 3) { app.buttons["Continue"].tap() }
        XCTAssertTrue(el("repoPicker").exists, "пропал выбор репо")
        el("computerPicker").tap()
        sleep(1)
        shot("61-computer-menu")
        pick("Mac mini Анна").tap()
        sleep(2)
        shot("62-new-chat-computer")
        XCTAssertTrue(el("computerPicker").label.contains("Mac mini Анна"), "выбор не встал: \(el("computerPicker").label)")
        el("composerField").tap()
        app.typeText("proverka")
        el("sendButton").tap()
        XCTAssertTrue(el("chatTitle").waitForExistence(timeout: 20), "чат не открылся")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Сумма чисел в файле")).firstMatch.waitForExistence(timeout: 20)
                      || app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Сумма чисел в файле")).firstMatch.exists, "ответа второго компьютера нет")
        shot("63-computer-feed")
        el("steps").tap()
        sleep(1)
        shot("63b-computer-steps")
        el("composerField").tap()
        app.typeText("dalshe")
        el("sendButton").tap()
        XCTAssertTrue(el("stopButton").waitForExistence(timeout: 15), "нет «Стоп» у идущей задачи")
        shot("64-computer-running")
        el("stopButton").tap()
        XCTAssertTrue(app.buttons["Остановить"].firstMatch.waitForExistence(timeout: 5), "«Стоп» не спросил")
        let ask = app.buttons.matching(identifier: "Остановить").allElementsBoundByIndex
        ask.last!.tap()
        sleep(5)
        shot("65-computer-stopped")

        el("newHere").tap()
        XCTAssertTrue(el("computerPicker").waitForExistence(timeout: 10), "нет выбора компьютера")
        XCTAssertTrue(el("computerPicker").label.contains("MacBook Air Олег"), "из чата второго стоит не главный: \(el("computerPicker").label)")
        shot("65b-new-chat-main-again")
        let far = get("/pcs/log")
        XCTAssertTrue(far.contains("POST /api/new"), "новый чат ушёл не туда")
        XCTAssertTrue(far.contains("/send"), "продолжение ушло не туда")
        XCTAssertTrue(far.contains("/stop"), "«Стоп» ушёл не туда")
        XCTAssertFalse(get("/api/log").contains("POST /api/new"), "новый чат ушёл и на главный")

        _ = get("/pcs/off")
        app.terminate(); app.launch()
        XCTAssertTrue(el("tab-Проверка разделов: всё готово").waitForExistence(timeout: 20), "список главного пропал")
        XCTAssertTrue(el("listComputer").label.contains("MacBook Air Олег"), "после перезапуска не главный: \(el("listComputer").label)")
        sleep(12)
        XCTAssertFalse(el("off-Mac mini Анна").exists, "о чужом компьютере сказано в главном списке")
        XCTAssertFalse(el("tab-Счёт строк").exists, "чат второго компьютера в главном списке после перезапуска")
        shot("66-computer-off")
        el("newChat").tap()
        XCTAssertTrue(el("computerPicker").waitForExistence(timeout: 10))
        XCTAssertTrue(el("computerPicker").label.contains("MacBook Air Олег"), "стоит прошлый выбор, а не главный: \(el("computerPicker").label)")
        el("computerPicker").tap()
        sleep(1)
        XCTAssertFalse(pick("Mac mini Анна").isEnabled, "компьютер без связи можно выбрать")
        shot("67-computer-off-menu")
        pick("MacBook Air Олег").tap()
        XCTAssertTrue(el("computerPicker").label.contains("MacBook Air Олег"), "главный не выбирается")
    }
}
