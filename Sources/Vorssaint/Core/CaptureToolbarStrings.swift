// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Localized strings for the capture toolbar, laid out like the system's
/// own (Command-Shift-5): its modes, its Options menu, the floating
/// thumbnail a recording leaves behind and the controls that stop one.
struct CaptureToolbarStrings {
    let optionsButton: String
    let captureButton: String
    let recordButton: String
    let closeButton: String
    let captureScreen: String
    let captureWindow: String
    let capturePortion: String
    let recordScreen: String
    let recordPortion: String
    let markupButton: String
    let timerLabel: String
    let timerNone: String
    /// Under the delay and countdown pickers in Settings.
    let timerCaption: String
    let copyToClipboardToggle: String
    let clipboardOnlyChoice: String
    let addLocationButton: String
    let removeLocationButton: String
    let copyToClipboardCaption: String
    let floatingThumbnailToggle: String
    let floatingThumbnailCaption: String
    let showClicksToggle: String
    let showClicksCaption: String
    let rememberSelectionToggle: String
    let showInFinder: String
    let stopHint: String
}

extension FeatureStrings {
    static func captureToolbar(_ language: AppLanguage) -> CaptureToolbarStrings {
        switch language {
        case .enUS: return .enUS
        case .ptBR: return .ptBR
        case .tr: return .tr
        case .ru: return .ru
        case .es: return .es
        case .sk: return .sk
        case .de: return .de
        case .fr: return .fr
        case .it: return .it
        case .ja: return .ja
        case .ko: return .ko
        case .zhHans: return .zhHans
        case .zhTW: return .zhTW
        case .zhHK: return .zhHK
        case .uk: return .uk
        case .nl: return .nl
        case .ca: return .ca
        case .cs: return .cs
        }
    }
}

extension CaptureToolbarStrings {
    static let enUS = CaptureToolbarStrings(
        optionsButton: "Options",
        captureButton: "Capture",
        recordButton: "Record",
        closeButton: "Close",
        captureScreen: "Capture entire screen",
        captureWindow: "Capture selected window",
        capturePortion: "Capture selected portion",
        recordScreen: "Record entire screen",
        recordPortion: "Record selected portion",
        markupButton: "Markup screenshot",
        timerLabel: "Timer",
        timerNone: "None",
        timerCaption: "In the capture toolbar, Capture and Record start at once and the timer button beside them waits. Captures without the toolbar always wait this long.",
        copyToClipboardToggle: "Copy to clipboard",
        clipboardOnlyChoice: "Clipboard only",
        addLocationButton: "Add location",
        removeLocationButton: "Remove location",
        copyToClipboardCaption: "Every screenshot and recording is saved and also put on the clipboard as a file, ready to paste into any app.",
        floatingThumbnailToggle: "Show floating thumbnail",
        floatingThumbnailCaption: "After you stop, the recording waits in a corner for a few seconds. Click it to trim and edit, drag it into an app, or let it save by itself.",
        showClicksToggle: "Show mouse clicks",
        showClicksCaption: "A recording saved without the editor marks every click with a ring.",
        rememberSelectionToggle: "Remember last selection",
        showInFinder: "Show in Finder",
        stopHint: "Stop a recording from the menu bar or with ⌃⌘⎋."
    )

    static let nl = CaptureToolbarStrings(
        optionsButton: "Opties",
        captureButton: "Vastleggen",
        recordButton: "Opnemen",
        closeButton: "Sluit",
        captureScreen: "Leg volledig scherm vast",
        captureWindow: "Leg geselecteerd venster vast",
        capturePortion: "Leg geselecteerd gedeelte vast",
        recordScreen: "Neem volledig scherm op",
        recordPortion: "Neem geselecteerd gedeelte op",
        markupButton: "Markeer schermafbeelding",
        timerLabel: "Timer",
        timerNone: "Geen",
        timerCaption: "In de opnamebalk beginnen Vastleggen en Opnemen meteen en wacht de timerknop ernaast. Opnamen zonder de balk wachten altijd zo lang.",
        copyToClipboardToggle: "Kopieer naar klembord",
        clipboardOnlyChoice: "Alleen klembord",
        addLocationButton: "Voeg locatie toe",
        removeLocationButton: "Verwijder locatie",
        copyToClipboardCaption: "Elke schermafbeelding en opname wordt bewaard en ook als bestand op het klembord gezet, klaar om in elke app te plakken.",
        floatingThumbnailToggle: "Toon zwevende miniatuur",
        floatingThumbnailCaption: "Na het stoppen wacht de opname een paar seconden in een hoek. Klik erop om in te korten en te bewerken, sleep hem naar een app of laat hem vanzelf bewaren.",
        showClicksToggle: "Toon muisklikken",
        showClicksCaption: "Een opname die zonder de editor wordt bewaard, markeert elke klik met een ring.",
        rememberSelectionToggle: "Onthoud laatste selectie",
        showInFinder: "Toon in Finder",
        stopHint: "Stop een opname via de menubalk of met ⌃⌘⎋."
    )

    static let ca = CaptureToolbarStrings(
        optionsButton: "Opcions",
        captureButton: "Captura",
        recordButton: "Grava",
        closeButton: "Tanca",
        captureScreen: "Captura tota la pantalla",
        captureWindow: "Captura la finestra seleccionada",
        capturePortion: "Captura la part seleccionada",
        recordScreen: "Grava tota la pantalla",
        recordPortion: "Grava la part seleccionada",
        markupButton: "Marca la captura",
        timerLabel: "Temporitzador",
        timerNone: "Cap",
        timerCaption: "A la barra de captura, Captura i Grava comencen de seguida i el botó del temporitzador del costat espera. Les captures sense la barra sempre esperen aquest temps.",
        copyToClipboardToggle: "Copia al porta-retalls",
        clipboardOnlyChoice: "Només porta-retalls",
        addLocationButton: "Afegeix una ubicació",
        removeLocationButton: "Elimina la ubicació",
        copyToClipboardCaption: "Cada captura i gravació es desa i també es posa al porta-retalls com a fitxer, a punt per enganxar-la a qualsevol app.",
        floatingThumbnailToggle: "Mostra la miniatura flotant",
        floatingThumbnailCaption: "Quan aturis la gravació, espera uns segons en una cantonada. Fes-hi clic per retallar-la i editar-la, arrossega-la a una app o deixa que es desi tota sola.",
        showClicksToggle: "Mostra els clics del ratolí",
        showClicksCaption: "Una gravació desada sense l’editor marca cada clic amb un anell.",
        rememberSelectionToggle: "Recorda l’última selecció",
        showInFinder: "Mostra al Finder",
        stopHint: "Atura una gravació des de la barra de menús o amb ⌃⌘⎋."
    )

    static let cs = CaptureToolbarStrings(
        optionsButton: "Volby",
        captureButton: "Pořídit",
        recordButton: "Nahrát",
        closeButton: "Zavřít",
        captureScreen: "Pořídit celou obrazovku",
        captureWindow: "Pořídit vybrané okno",
        capturePortion: "Pořídit vybranou část",
        recordScreen: "Nahrát celou obrazovku",
        recordPortion: "Nahrát vybranou část",
        markupButton: "Označit snímek",
        timerLabel: "Časovač",
        timerNone: "Žádný",
        timerCaption: "Na panelu snímání začnou Pořídit a Nahrát hned a tlačítko časovače vedle nich čeká. Snímání bez panelu čeká vždy takto dlouho.",
        copyToClipboardToggle: "Kopírovat do schránky",
        clipboardOnlyChoice: "Jen schránka",
        addLocationButton: "Přidat umístění",
        removeLocationButton: "Odstranit umístění",
        copyToClipboardCaption: "Každý snímek obrazovky a záznam se uloží a navíc vloží do schránky jako soubor, připravený k vložení do libovolné aplikace.",
        floatingThumbnailToggle: "Zobrazit plovoucí miniaturu",
        floatingThumbnailCaption: "Po zastavení záznam na několik sekund počká v rohu. Kliknutím ho oříznete a upravíte, přetáhnete do aplikace, nebo ho nechte uložit samotný.",
        showClicksToggle: "Zobrazit kliknutí myši",
        showClicksCaption: "Záznam uložený bez editoru označí každé kliknutí kroužkem.",
        rememberSelectionToggle: "Pamatovat si poslední výběr",
        showInFinder: "Zobrazit ve Finderu",
        stopHint: "Záznam zastavíte z řádku nabídek nebo zkratkou ⌃⌘⎋."
    )

    static let ptBR = CaptureToolbarStrings(
        optionsButton: "Opções",
        captureButton: "Capturar",
        recordButton: "Gravar",
        closeButton: "Fechar",
        captureScreen: "Capturar a tela inteira",
        captureWindow: "Capturar a janela selecionada",
        capturePortion: "Capturar a parte selecionada",
        recordScreen: "Gravar a tela inteira",
        recordPortion: "Gravar a parte selecionada",
        markupButton: "Marcar captura",
        timerLabel: "Timer",
        timerNone: "Nenhum",
        timerCaption: "Na barra de captura, Capturar e Gravar começam na hora e o botão do timer ao lado espera. Capturas sem a barra sempre esperam esse tempo.",
        copyToClipboardToggle: "Copiar para a área de transferência",
        clipboardOnlyChoice: "Somente área de transferência",
        addLocationButton: "Adicionar local",
        removeLocationButton: "Remover local",
        copyToClipboardCaption: "Cada captura e gravação é salva e também vai para a área de transferência como arquivo, pronta para colar em qualquer app.",
        floatingThumbnailToggle: "Mostrar miniatura flutuante",
        floatingThumbnailCaption: "Ao parar, a gravação espera alguns segundos num canto. Clique nela para cortar e editar, arraste para um app ou deixe que ela seja salva sozinha.",
        showClicksToggle: "Mostrar cliques do mouse",
        showClicksCaption: "Uma gravação salva sem o editor marca cada clique com um anel.",
        rememberSelectionToggle: "Lembrar a última seleção",
        showInFinder: "Mostrar no Finder",
        stopHint: "Pare a gravação pela barra de menus ou com ⌃⌘⎋."
    )

    static let tr = CaptureToolbarStrings(
        optionsButton: "Seçenekler",
        captureButton: "Çek",
        recordButton: "Kaydı başlat",
        closeButton: "Kapat",
        captureScreen: "Tüm ekranın resmini çek",
        captureWindow: "Seçili pencerenin resmini çek",
        capturePortion: "Seçili bölümün resmini çek",
        recordScreen: "Tüm ekranı kaydet",
        recordPortion: "Seçili bölümü kaydet",
        markupButton: "Ekran resmine işaretleme yap",
        timerLabel: "Zamanlayıcı",
        timerNone: "Yok",
        timerCaption: "Çekim araç çubuğunda Çek ve Kaydı başlat hemen başlar, yanlarındaki zamanlayıcı düğmesi bekler. Araç çubuğu olmadan yapılan çekimler her zaman bu kadar bekler.",
        copyToClipboardToggle: "Panoya kopyala",
        clipboardOnlyChoice: "Yalnızca pano",
        addLocationButton: "Konum ekle",
        removeLocationButton: "Konumu kaldır",
        copyToClipboardCaption: "Her ekran resmi ve kayıt kaydedilir ve dosya olarak panoya da konur, her uygulamaya yapıştırılmaya hazırdır.",
        floatingThumbnailToggle: "Yüzen küçük resmi göster",
        floatingThumbnailCaption: "Durdurduğunuzda kayıt birkaç saniye bir köşede bekler. Budayıp düzenlemek için tıklayın, bir uygulamaya sürükleyin ya da kendiliğinden kaydedilmesine izin verin.",
        showClicksToggle: "Fare tıklamalarını göster",
        showClicksCaption: "Düzenleyici olmadan kaydedilen bir kayıtta her tıklama bir halkayla işaretlenir.",
        rememberSelectionToggle: "Son seçimi hatırla",
        showInFinder: "Finder’da göster",
        stopHint: "Kaydı menü çubuğundan ya da ⌃⌘⎋ ile durdurun."
    )

    static let ru = CaptureToolbarStrings(
        optionsButton: "Параметры",
        captureButton: "Снимок",
        recordButton: "Запись",
        closeButton: "Закрыть",
        captureScreen: "Снимок всего экрана",
        captureWindow: "Снимок выбранного окна",
        capturePortion: "Снимок выбранной области",
        recordScreen: "Запись всего экрана",
        recordPortion: "Запись выбранной области",
        markupButton: "Разметить снимок",
        timerLabel: "Таймер",
        timerNone: "Нет",
        timerCaption: "На панели захвата «Снимок» и «Запись» начинаются сразу, а кнопка таймера рядом с ними ждёт. Захват без панели всегда ждёт указанное время.",
        copyToClipboardToggle: "Копировать в буфер обмена",
        clipboardOnlyChoice: "Только буфер обмена",
        addLocationButton: "Добавить папку",
        removeLocationButton: "Убрать папку",
        copyToClipboardCaption: "Каждый снимок и каждая запись сохраняются и попадают в буфер обмена как файл, готовый для вставки в любое приложение.",
        floatingThumbnailToggle: "Показывать плавающую миниатюру",
        floatingThumbnailCaption: "После остановки запись несколько секунд ждёт в углу. Нажмите на неё, чтобы обрезать и отредактировать, перетащите в приложение или дайте ей сохраниться самой.",
        showClicksToggle: "Показывать нажатия мыши",
        showClicksCaption: "В записи, сохранённой без редактора, каждое нажатие отмечено кольцом.",
        rememberSelectionToggle: "Запоминать последний выбор",
        showInFinder: "Показать в Finder",
        stopHint: "Остановите запись в строке меню или сочетанием ⌃⌘⎋."
    )

    static let es = CaptureToolbarStrings(
        optionsButton: "Opciones",
        captureButton: "Capturar",
        recordButton: "Grabar",
        closeButton: "Cerrar",
        captureScreen: "Capturar toda la pantalla",
        captureWindow: "Capturar la ventana seleccionada",
        capturePortion: "Capturar la parte seleccionada",
        recordScreen: "Grabar toda la pantalla",
        recordPortion: "Grabar la parte seleccionada",
        markupButton: "Anotar captura",
        timerLabel: "Temporizador",
        timerNone: "Ninguno",
        timerCaption: "En la barra de captura, Capturar y Grabar empiezan al momento y el botón del temporizador de al lado espera. Las capturas sin la barra siempre esperan este tiempo.",
        copyToClipboardToggle: "Copiar al portapapeles",
        clipboardOnlyChoice: "Solo portapapeles",
        addLocationButton: "Añadir ubicación",
        removeLocationButton: "Quitar ubicación",
        copyToClipboardCaption: "Cada captura y grabación se guarda y además va al portapapeles como archivo, lista para pegar en cualquier app.",
        floatingThumbnailToggle: "Mostrar miniatura flotante",
        floatingThumbnailCaption: "Al detenerla, la grabación espera unos segundos en una esquina. Haz clic para recortarla y editarla, arrástrala a una app o deja que se guarde sola.",
        showClicksToggle: "Mostrar clics del ratón",
        showClicksCaption: "Una grabación guardada sin el editor marca cada clic con un anillo.",
        rememberSelectionToggle: "Recordar la última selección",
        showInFinder: "Mostrar en Finder",
        stopHint: "Detén la grabación desde la barra de menús o con ⌃⌘⎋."
    )

    static let sk = CaptureToolbarStrings(
        optionsButton: "Možnosti",
        captureButton: "Zachytiť",
        recordButton: "Nahrať",
        closeButton: "Zavrieť",
        captureScreen: "Zachytiť celú obrazovku",
        captureWindow: "Zachytiť vybrané okno",
        capturePortion: "Zachytiť vybranú časť",
        recordScreen: "Nahrať celú obrazovku",
        recordPortion: "Nahrať vybranú časť",
        markupButton: "Označiť snímku",
        timerLabel: "Časovač",
        timerNone: "Žiadny",
        timerCaption: "Na paneli snímania začnú Zachytiť a Nahrať hneď a tlačidlo časovača vedľa nich čaká. Snímanie bez panela čaká vždy takto dlho.",
        copyToClipboardToggle: "Kopírovať do schránky",
        clipboardOnlyChoice: "Iba schránka",
        addLocationButton: "Pridať umiestnenie",
        removeLocationButton: "Odstrániť umiestnenie",
        copyToClipboardCaption: "Každá snímka a nahrávka sa uloží a zároveň sa vloží do schránky ako súbor, pripravená na vloženie do ľubovoľnej aplikácie.",
        floatingThumbnailToggle: "Zobraziť plávajúcu miniatúru",
        floatingThumbnailCaption: "Po zastavení nahrávka niekoľko sekúnd počká v rohu. Kliknutím ju skrátite a upravíte, môžete ju pretiahnuť do aplikácie alebo ju nechať uložiť samu.",
        showClicksToggle: "Zobraziť kliknutia myši",
        showClicksCaption: "Nahrávka uložená bez editora označí každé kliknutie krúžkom.",
        rememberSelectionToggle: "Pamätať si posledný výber",
        showInFinder: "Zobraziť vo Finderi",
        stopHint: "Nahrávanie zastavíte na lište menu alebo skratkou ⌃⌘⎋."
    )

    static let de = CaptureToolbarStrings(
        optionsButton: "Optionen",
        captureButton: "Aufnehmen",
        recordButton: "Aufzeichnen",
        closeButton: "Schließen",
        captureScreen: "Gesamten Bildschirm aufnehmen",
        captureWindow: "Ausgewähltes Fenster aufnehmen",
        capturePortion: "Ausgewählten Bereich aufnehmen",
        recordScreen: "Gesamten Bildschirm aufzeichnen",
        recordPortion: "Ausgewählten Bereich aufzeichnen",
        markupButton: "Bildschirmfoto markieren",
        timerLabel: "Timer",
        timerNone: "Ohne",
        timerCaption: "In der Aufnahmeleiste starten Aufnehmen und Aufzeichnen sofort, die Timer-Taste daneben wartet. Aufnahmen ohne die Leiste warten immer so lange.",
        copyToClipboardToggle: "In die Zwischenablage kopieren",
        clipboardOnlyChoice: "Nur Zwischenablage",
        addLocationButton: "Speicherort hinzufügen",
        removeLocationButton: "Speicherort entfernen",
        copyToClipboardCaption: "Jedes Bildschirmfoto und jede Aufnahme wird gesichert und zusätzlich als Datei in die Zwischenablage gelegt, bereit zum Einsetzen in jeder App.",
        floatingThumbnailToggle: "Schwebende Miniatur anzeigen",
        floatingThumbnailCaption: "Nach dem Stoppen wartet die Aufnahme einige Sekunden in einer Ecke. Klicke darauf zum Kürzen und Bearbeiten, ziehe sie in eine App oder lass sie von selbst sichern.",
        showClicksToggle: "Mausklicks anzeigen",
        showClicksCaption: "Eine ohne Editor gesicherte Aufnahme markiert jeden Klick mit einem Ring.",
        rememberSelectionToggle: "Letzte Auswahl merken",
        showInFinder: "Im Finder anzeigen",
        stopHint: "Stoppe eine Aufnahme in der Menüleiste oder mit ⌃⌘⎋."
    )

    static let fr = CaptureToolbarStrings(
        optionsButton: "Options",
        captureButton: "Capturer",
        recordButton: "Enregistrer",
        closeButton: "Fermer",
        captureScreen: "Capturer l’écran entier",
        captureWindow: "Capturer la fenêtre sélectionnée",
        capturePortion: "Capturer la portion sélectionnée",
        recordScreen: "Enregistrer l’écran entier",
        recordPortion: "Enregistrer la portion sélectionnée",
        markupButton: "Annoter la capture",
        timerLabel: "Minuteur",
        timerNone: "Aucun",
        timerCaption: "Dans la barre de capture, Capturer et Enregistrer démarrent aussitôt et le bouton du minuteur à côté attend. Les captures sans la barre attendent toujours cette durée.",
        copyToClipboardToggle: "Copier dans le presse-papiers",
        clipboardOnlyChoice: "Presse-papiers uniquement",
        addLocationButton: "Ajouter un emplacement",
        removeLocationButton: "Retirer l’emplacement",
        copyToClipboardCaption: "Chaque capture et chaque enregistrement sont sauvegardés et placés aussi dans le presse-papiers sous forme de fichier, prêts à coller dans n’importe quelle app.",
        floatingThumbnailToggle: "Afficher la vignette flottante",
        floatingThumbnailCaption: "Après l’arrêt, l’enregistrement attend quelques secondes dans un coin. Cliquez dessus pour le rogner et le modifier, faites-le glisser dans une app ou laissez-le s’enregistrer tout seul.",
        showClicksToggle: "Afficher les clics de la souris",
        showClicksCaption: "Un enregistrement sauvegardé sans l’éditeur marque chaque clic d’un anneau.",
        rememberSelectionToggle: "Mémoriser la dernière sélection",
        showInFinder: "Afficher dans le Finder",
        stopHint: "Arrêtez l’enregistrement depuis la barre des menus ou avec ⌃⌘⎋."
    )

    static let it = CaptureToolbarStrings(
        optionsButton: "Opzioni",
        captureButton: "Cattura",
        recordButton: "Registra",
        closeButton: "Chiudi",
        captureScreen: "Cattura schermo intero",
        captureWindow: "Cattura finestra selezionata",
        capturePortion: "Cattura porzione selezionata",
        recordScreen: "Registra schermo intero",
        recordPortion: "Registra porzione selezionata",
        markupButton: "Annota istantanea",
        timerLabel: "Timer",
        timerNone: "Nessuno",
        timerCaption: "Nella barra di cattura, Cattura e Registra partono subito e il pulsante del timer accanto aspetta. Le catture senza la barra aspettano sempre questo tempo.",
        copyToClipboardToggle: "Copia negli appunti",
        clipboardOnlyChoice: "Solo appunti",
        addLocationButton: "Aggiungi posizione",
        removeLocationButton: "Rimuovi posizione",
        copyToClipboardCaption: "Ogni istantanea e registrazione viene salvata e messa anche negli appunti come file, pronta da incollare in qualsiasi app.",
        floatingThumbnailToggle: "Mostra miniatura mobile",
        floatingThumbnailCaption: "Dopo l’arresto, la registrazione aspetta qualche secondo in un angolo. Fai clic per tagliarla e modificarla, trascinala in un’app o lasciala salvare da sola.",
        showClicksToggle: "Mostra i clic del mouse",
        showClicksCaption: "Una registrazione salvata senza l’editor segna ogni clic con un anello.",
        rememberSelectionToggle: "Ricorda l’ultima selezione",
        showInFinder: "Mostra nel Finder",
        stopHint: "Interrompi la registrazione dalla barra dei menu o con ⌃⌘⎋."
    )

    static let ja = CaptureToolbarStrings(
        optionsButton: "オプション",
        captureButton: "取り込む",
        recordButton: "収録",
        closeButton: "閉じる",
        captureScreen: "画面全体を取り込む",
        captureWindow: "選択したウインドウを取り込む",
        capturePortion: "選択部分を取り込む",
        recordScreen: "画面全体を収録",
        recordPortion: "選択部分を収録",
        markupButton: "スクリーンショットにマークアップ",
        timerLabel: "タイマー",
        timerNone: "なし",
        timerCaption: "取り込みツールバーでは、「取り込む」と「収録」はすぐに始まり、横のタイマーボタンは待ってから始まります。ツールバーを使わない取り込みは、常にこの時間だけ待ちます。",
        copyToClipboardToggle: "クリップボードにコピー",
        clipboardOnlyChoice: "クリップボードのみ",
        addLocationButton: "保存先を追加",
        removeLocationButton: "保存先を削除",
        copyToClipboardCaption: "スクリーンショットと収録はすべて保存され、ファイルとしてクリップボードにも入るので、どのアプリにもそのままペーストできます。",
        floatingThumbnailToggle: "フローティングサムネールを表示",
        floatingThumbnailCaption: "停止すると、収録は数秒間画面の隅で待機します。クリックするとトリムと編集ができ、アプリにドラッグすることも、そのまま自動で保存させることもできます。",
        showClicksToggle: "マウスのクリックを表示",
        showClicksCaption: "エディタを使わずに保存した収録では、クリックごとにリングが表示されます。",
        rememberSelectionToggle: "最後の選択部分を記憶",
        showInFinder: "Finderに表示",
        stopHint: "メニューバーまたは⌃⌘⎋で収録を停止できます。"
    )

    static let ko = CaptureToolbarStrings(
        optionsButton: "옵션",
        captureButton: "캡처",
        recordButton: "기록",
        closeButton: "닫기",
        captureScreen: "전체 화면 캡처",
        captureWindow: "선택한 윈도우 캡처",
        capturePortion: "선택 부분 캡처",
        recordScreen: "전체 화면 기록",
        recordPortion: "선택 부분 기록",
        markupButton: "스크린샷 마크업",
        timerLabel: "타이머",
        timerNone: "없음",
        timerCaption: "캡처 도구 막대에서 캡처와 기록은 바로 시작되고, 옆의 타이머 버튼은 기다린 뒤 시작됩니다. 도구 막대 없이 캡처하면 항상 이 시간만큼 기다립니다.",
        copyToClipboardToggle: "클립보드에 복사",
        clipboardOnlyChoice: "클립보드만",
        addLocationButton: "위치 추가",
        removeLocationButton: "위치 제거",
        copyToClipboardCaption: "모든 스크린샷과 화면 기록은 저장되고 파일로 클립보드에도 복사되어, 어떤 앱에든 바로 붙여넣을 수 있습니다.",
        floatingThumbnailToggle: "플로팅 썸네일 보기",
        floatingThumbnailCaption: "중지하면 화면 기록이 몇 초 동안 모서리에서 기다립니다. 클릭하여 다듬고 편집하거나, 앱으로 드래그하거나, 자동으로 저장되게 둘 수 있습니다.",
        showClicksToggle: "마우스 클릭 보기",
        showClicksCaption: "편집기 없이 저장한 화면 기록에는 클릭마다 링이 표시됩니다.",
        rememberSelectionToggle: "마지막 선택 영역 기억",
        showInFinder: "Finder에서 보기",
        stopHint: "메뉴 막대나 ⌃⌘⎋로 화면 기록을 중지할 수 있습니다."
    )

    static let zhHans = CaptureToolbarStrings(
        optionsButton: "选项",
        captureButton: "捕捉",
        recordButton: "录制",
        closeButton: "关闭",
        captureScreen: "捕捉整个屏幕",
        captureWindow: "捕捉所选窗口",
        capturePortion: "捕捉所选部分",
        recordScreen: "录制整个屏幕",
        recordPortion: "录制所选部分",
        markupButton: "标记截屏",
        timerLabel: "定时器",
        timerNone: "无",
        timerCaption: "在捕捉工具栏中，“捕捉”和“录制”会立即开始，旁边的定时器按钮会先等待。不使用工具栏的捕捉始终等待这段时间。",
        copyToClipboardToggle: "拷贝到剪贴板",
        clipboardOnlyChoice: "仅剪贴板",
        addLocationButton: "添加位置",
        removeLocationButton: "移除位置",
        copyToClipboardCaption: "每张截屏和每段录制都会存储，并以文件形式放到剪贴板，可直接粘贴到任何 App。",
        floatingThumbnailToggle: "显示浮动缩略图",
        floatingThumbnailCaption: "停止后，录制内容会在角落停留几秒。点按它可以修剪和编辑，也可以拖到 App 中，或让它自动存储。",
        showClicksToggle: "显示鼠标点按",
        showClicksCaption: "不经过编辑器存储的录制内容会用圆环标出每次点按。",
        rememberSelectionToggle: "记住上次选择",
        showInFinder: "在访达中显示",
        stopHint: "可以从菜单栏或按 ⌃⌘⎋ 停止录制。"
    )

    static let zhTW = CaptureToolbarStrings(
        optionsButton: "選項",
        captureButton: "擷取",
        recordButton: "錄製",
        closeButton: "關閉",
        captureScreen: "擷取整個螢幕",
        captureWindow: "擷取所選視窗",
        capturePortion: "擷取所選部分",
        recordScreen: "錄製整個螢幕",
        recordPortion: "錄製所選部分",
        markupButton: "標示截圖",
        timerLabel: "計時器",
        timerNone: "無",
        timerCaption: "在擷取工具列中，「擷取」和「錄製」會立即開始，旁邊的計時器按鈕會先等待。不使用工具列的擷取一律等待這段時間。",
        copyToClipboardToggle: "拷貝到剪貼板",
        clipboardOnlyChoice: "僅剪貼板",
        addLocationButton: "加入位置",
        removeLocationButton: "移除位置",
        copyToClipboardCaption: "每張截圖和每段錄影都會儲存，並以檔案形式放到剪貼板，可直接貼到任何 App。",
        floatingThumbnailToggle: "顯示浮動縮覽圖",
        floatingThumbnailCaption: "停止後，錄影會在角落停留幾秒。按一下即可修剪和編輯，也可以拖到 App 中，或讓它自動儲存。",
        showClicksToggle: "顯示滑鼠點按",
        showClicksCaption: "未經編輯器儲存的錄影會用圓環標示每次點按。",
        rememberSelectionToggle: "記住上次的選擇範圍",
        showInFinder: "在 Finder 中顯示",
        stopHint: "可從選單列或按 ⌃⌘⎋ 停止錄影。"
    )

    static let zhHK = CaptureToolbarStrings(
        optionsButton: "選項",
        captureButton: "擷取",
        recordButton: "錄製",
        closeButton: "關閉",
        captureScreen: "擷取整個螢幕",
        captureWindow: "擷取所選視窗",
        capturePortion: "擷取所選部分",
        recordScreen: "錄製整個螢幕",
        recordPortion: "錄製所選部分",
        markupButton: "標示截圖",
        timerLabel: "計時器",
        timerNone: "無",
        timerCaption: "使用擷取工具列時，「擷取」和「錄製」會即時開始，旁邊的計時器按鈕會先等待。不使用工具列的擷取一律等待這段時間。",
        copyToClipboardToggle: "拷貝到剪貼板",
        clipboardOnlyChoice: "僅剪貼板",
        addLocationButton: "加入位置",
        removeLocationButton: "移除位置",
        copyToClipboardCaption: "每張截圖和每段錄影都會儲存，並以檔案形式放到剪貼板，可直接貼到任何 App。",
        floatingThumbnailToggle: "顯示浮動縮圖",
        floatingThumbnailCaption: "停止後，錄影會在角落停留幾秒。按一下即可修剪和編輯，亦可拖到 App 中，或讓它自動儲存。",
        showClicksToggle: "顯示滑鼠點按",
        showClicksCaption: "未經編輯器儲存的錄影會以圓環標示每次點按。",
        rememberSelectionToggle: "記住上次的選擇範圍",
        showInFinder: "在 Finder 中顯示",
        stopHint: "可從選單列或按 ⌃⌘⎋ 停止錄影。"
    )

    static let uk = CaptureToolbarStrings(
        optionsButton: "Параметри",
        captureButton: "Знімок",
        recordButton: "Запис",
        closeButton: "Закрити",
        captureScreen: "Знімок усього екрана",
        captureWindow: "Знімок вибраного вікна",
        capturePortion: "Знімок вибраної області",
        recordScreen: "Запис усього екрана",
        recordPortion: "Запис вибраної області",
        markupButton: "Розмітити знімок",
        timerLabel: "Таймер",
        timerNone: "Немає",
        timerCaption: "На панелі захоплення «Знімок» і «Запис» починаються одразу, а кнопка таймера поруч чекає. Захоплення без панелі завжди чекає вказаний час.",
        copyToClipboardToggle: "Копіювати в буфер обміну",
        clipboardOnlyChoice: "Лише буфер обміну",
        addLocationButton: "Додати папку",
        removeLocationButton: "Прибрати папку",
        copyToClipboardCaption: "Кожен знімок і кожен запис зберігаються та потрапляють у буфер обміну як файл, готовий до вставлення в будь-який застосунок.",
        floatingThumbnailToggle: "Показувати плаваючу мініатюру",
        floatingThumbnailCaption: "Після зупинки запис кілька секунд чекає в куті. Натисніть на нього, щоб обрізати й відредагувати, перетягніть у застосунок або дайте йому зберегтися самому.",
        showClicksToggle: "Показувати натискання миші",
        showClicksCaption: "Запис, збережений без редактора, позначає кожне натискання кільцем.",
        rememberSelectionToggle: "Запам’ятовувати останній вибір",
        showInFinder: "Показати у Finder",
        stopHint: "Зупиніть запис у рядку меню або сполученням ⌃⌘⎋."
    )
}
