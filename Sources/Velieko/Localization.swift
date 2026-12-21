import Foundation

/// Language of the app itself, chosen under Settings.
enum AppLanguage: String, Codable, CaseIterable {
    case english = "en"
    case dutch = "nl"
    case system

    /// Languages are shown in their own language, so you can always find yours.
    var label: String {
        switch self {
        case .english: return "English"
        case .dutch: return "Nederlands"
        case .system: return L("Same as my Mac")
        }
    }

    /// Code of the language that is shown. Unknown Mac languages get English.
    var code: String {
        guard self == .system else { return rawValue }
        let mac = (Locale.preferredLanguages.first ?? "en").prefix(2).lowercased()
        return Translations.all[String(mac)] == nil ? "en" : String(mac)
    }
}

/// Translates a text. The English text is the key; a missing translation simply
/// shows the English one. Values go in with `%@` / `%d`.
func L(_ english: String, _ values: CVarArg...) -> String {
    let text = Translations.current[english] ?? english
    return values.isEmpty ? text : String(format: text, arguments: values)
}

/// To add a language: add a case to `AppLanguage` and a table here.
enum Translations {
    private(set) static var current: [String: String] = [:]

    static func use(_ language: AppLanguage) { current = all[language.code] ?? [:] }

    static let all: [String: [String: String]] = ["en": [:], "nl": dutch]

    private static let dutch: [String: String] = [
        // Window
        "Use everywhere": "Overal gebruiken",
        "Also on the other places": "Ook op de andere plekken",
        "Turn on": "Aanzetten",
        "Turn off": "Uitzetten",
        "Click a wallpaper below to use it here.": "Klik hieronder op een wallpaper om die hier te gebruiken.",
        "Click another wallpaper below to change it. Sound is always off here.": "Klik hieronder op een andere wallpaper om te wisselen. Hier is het geluid altijd uit.",
        "The lock screen now shows a still picture of it.": "Het lockscreen toont er nu een stilstaand plaatje van.",
        "Make it move": "Laat het bewegen",
        "Show a still picture": "Toon een foto",
        "Lock screen black or wrong?": "Lockscreen zwart of verkeerd?",
        "The lock screen shows a still picture": "Het lockscreen toont een stilstaande foto",
        "Moving wallpapers need macOS 14 or newer, so the screen saver cannot show it.": "Bewegende achtergronden hebben macOS 14 of nieuwer nodig, dus de screensaver kan dit niet tonen.",
        "This Mac cannot show it as screen saver yet. Choose a moving wallpaper in System Settings once, then open Velieko again.": "Deze Mac kan dit nog niet als screensaver tonen. Kies één keer een bewegende achtergrond in Systeeminstellingen en open Velieko daarna opnieuw.",
        "The moving lock screen did not work, so it shows a still picture. Velieko tries again the next time you save.": "Het bewegende lockscreen lukte niet, dus je ziet een stilstaand plaatje. Velieko probeert het opnieuw als je de volgende keer op Bewaar klikt.",
        "Moving wallpapers need macOS 14 or newer, so the lock screen shows a still picture.": "Bewegende achtergronden hebben macOS 14 of nieuwer nodig, dus het lockscreen toont een stilstaand plaatje.",
        "This Mac cannot show a moving lock screen yet. Choose a moving wallpaper in System Settings once, then open Velieko again.": "Deze Mac kan nog geen bewegend lockscreen tonen. Kies één keer een bewegende achtergrond in Systeeminstellingen en open Velieko daarna opnieuw.",
        "Open Wallpaper settings": "Open Achtergrond-instellingen",
        "The lock screen moves after a moment": "Het lockscreen beweegt over een paar tellen",
        "Tick the videos and photos that take turns": "Vink aan welke video's en foto's elkaar afwisselen",
        "Lock screen and screen saver": "Lockscreen en screensaver",
        "Screen saver starts after": "Screensaver start na",
        "More options": "Meer opties",
        "Fewer options": "Minder opties",
        "You don't have the video “%@”.": "Je hebt de video “%@” niet.",
        "Saved. Your Mac never starts the screen saver; choose a time under Settings.": "Bewaard. Je Mac start de screensaver nooit; kies een tijd bij Instellingen.",
        "Wallpaper": "Wallpaper",
        "Settings": "Instellingen",
        "Save": "Bewaar",
        "Cancel": "Annuleer",
        "Saved": "Bewaard",
        "Changes undone": "Wijzigingen ongedaan gemaakt",
        "Not saved yet": "Nog niet bewaard",
        "Save your changes?": "Wijzigingen bewaren?",
        "Your wallpaper stays as it is if you don't save.": "Als je niet bewaart, blijft je wallpaper zoals hij is.",
        "Don't Save": "Bewaar niet",
        // Gallery
        "My videos and photos": "Mijn video's en foto's",
        "Templates": "Sjablonen",
        "Add video or photo": "Video of foto",
        "Video or photo…": "Video of foto…",
        "Link or share code…": "Link of deelcode…",
        "Velieko file (.lwp)…": "Velieko-bestand (.lwp)…",
        "File not found": "Bestand niet gevonden",
        "Listen": "Luisteren",
        // Templates
        "Mountain Day": "Bergdag", "From sunrise to starry night, along with your clock": "Van zonsopkomst tot sterrennacht, met je klok mee",
        "Forest Road": "Bosweg", "Aurora": "Poollicht", "Blue Planet": "Blauwe planeet", "Sunrise Lake": "Bergmeer",
        "Waterfall": "Waterval", "Grand Canyon": "Grand Canyon", "Space": "Space",
        "Sunlight and floating dust": "Zonlicht en zwevend stof",
        "Northern lights seen from space": "Noorderlicht, gezien vanuit de ruimte",
        "Clouds and oceans from the space station": "Wolken en oceanen vanuit het ruimtestation",
        "A red mountain in still water": "Een rode berg in stil water",
        "Falling water in a green forest": "Vallend water in een groen bos",
        "Clouds drifting over the canyon": "Wolken die over de kloof trekken",
        "Colourful clouds and twinkling stars": "Kleurige nevel en fonkelende sterren",
        // Options of the chosen wallpaper
        "Video": "Video",
        "Video · %@": "Video · %@",
        "Volume": "Volume",
        "Off": "Uit",
        "Speed": "Snelheid",
        "Start": "Begin",
        "End": "Einde",
        "Photo": "Foto", "Effect": "Effect", "Amount": "Hoeveelheid", "Moves slowly": "Beweegt langzaam",
        "None": "Geen", "Snow": "Sneeuw", "Rain": "Regen", "Light rays": "Lichtstralen", "Floating dust": "Zwevend stof",
        "Mist": "Mist", "Twinkling stars": "Fonkelende sterren",
        "Switch automatically": "Wissel automatisch",
        "Every": "Elke",
        "Random order": "Willekeurige volgorde",
        "%d min": "%d min",
        "Share": "Deel",
        "Copy link": "Kopieer link",
        "Copy share code": "Kopieer deelcode",
        "Save as file…": "Bewaar als bestand…",
        "Remove…": "Verwijder…",
        "Remove “%@”?": "“%@” verwijderen?",
        "The copy in Velieko is deleted. Your original file stays where it is.": "De kopie in Velieko wordt gewist. Je originele bestand blijft staan.",
        "Remove": "Verwijder",
        "Removed": "Verwijderd",
        // Places
        "Desktop": "Bureaublad",
        "Lock screen": "Lockscreen",
        "Moving lock screen (experimental)": "Bewegend lockscreen (experimenteel)",
        "Without this, the lock screen shows a still picture. After each change it takes a moment before the moving version is ready.": "Zonder deze optie is het lockscreen een stilstaand beeld. Na elke wijziging duurt het even voor de bewegende versie klaar is.",
        "Screen saver": "Screensaver",
        "Never": "Nooit",
        "Try it now": "Probeer nu",
        // Settings
        "General": "Algemeen",
        "Language": "Taal",
        "Same as my Mac": "Zelfde als mijn Mac",
        "Open when I log in": "Open als ik inlog",
        "Tell me about new versions": "Meld nieuwe versies",
        "Mute all wallpapers": "Demp alle wallpapers",
        "Look": "Uiterlijk",
        "Start with a theme": "Begin met een thema",
        "Make it your own": "Maak het van jou",
        "Reset": "Herstel",
        "Colour of buttons": "Kleur van de knoppen",
        "Colour of the theme": "Kleur van het thema",
        "Colour of the wallpaper": "Kleur van de wallpaper",
        "Your own colour": "Je eigen kleur",
        "Background": "Achtergrond", "Theme": "Thema", "Colour": "Kleur",
        "Corners": "Hoeken", "Straight or round": "Recht of rond",
        "Panels": "Vlakken", "See-through or solid": "Doorschijnend of dicht",
        "Pictures": "Plaatjes", "Size of the wallpapers in the list": "Grootte van de wallpapers in de lijst",
        "Letters": "Letters", "Round": "Rond", "Book": "Boek", "Typewriter": "Typemachine",
        "Same as theme": "Zoals het thema",
        "Names below the wallpapers": "Namen onder de wallpapers",
        "Surprise me": "Verras me", "A new look with one click": "Een nieuwe look met één klik",
        "Try": "Probeer", "Back": "Terug",
        "System": "Systeem", "Light": "Licht", "Dark": "Donker",
        "Standard": "Standaard", "Blur": "Blur",
        "Frost & Snow": "Frost & Snow", "Sunset": "Zonsondergang", "Midnight": "Middernacht", "Blue": "Blauw", "Green": "Groen",
        "Like macOS": "Zoals macOS", "See-through": "Doorschijnend", "Ice and snow": "IJs en sneeuw",
        "Stars and clouds": "Sterren en nevels", "Northern lights": "Noorderlicht",
        "Warm evening sky": "Warme avondlucht", "Calm and almost black": "Rustig en bijna zwart", "One colour": "Eén kleur",
        "Quality": "Kwaliteit", "Profile": "Profiel", "Battery": "Batterij", "Balanced": "Gebalanceerd",
        "Sharpness": "Scherpte", "Smoothness": "Vloeiendheid", "Original": "Origineel",
        "%d frames per second": "%d beelden per seconde",
        "Lower uses less battery. For a heavy video, Velieko makes a lighter copy once; your own video is not changed.": "Lager kost minder batterij. Van een zware video maakt Velieko één keer een lichtere kopie; je eigen video verandert niet.",
        "Making a lighter version of your video…": "Lichtere versie van je video maken…",
        "The lighter version is ready": "De lichtere versie is klaar",
        "Save battery": "Batterij sparen",
        "Sound and pausing": "Geluid en pauze",
        "When I use another app": "Als ik een andere app gebruik",
        "When another app plays sound": "Als een andere app geluid maakt",
        "When an app fills the screen": "Als een app het scherm vult",
        "On battery": "Op batterij",
        "When the screen is locked": "Als het scherm vergrendeld is",
        "When I'm away for 10 minutes": "Als ik 10 minuten weg ben",
        "Keep playing": "Doorspelen", "Mute": "Dempen", "Pause": "Pauzeren",
        "Rules for an app": "Regels per app",
        "For example: always pause while you play a certain game.": "Bijvoorbeeld: altijd pauzeren bij een bepaalde game.",
        "Add app…": "App toevoegen…", "Another app…": "Andere app…",
        "Pause while I use it": "Pauzeer als ik hem gebruik", "Mute while I use it": "Demp als ik hem gebruik",
        "Keep playing while I use it": "Speel door als ik hem gebruik",
        "Pause while it is open": "Pauzeer zolang hij open is", "Mute while it is open": "Demp zolang hij open is",
        "%@ in use": "%@ in gebruik", "%@ is open": "%@ is open",
        "Shortcuts": "Sneltoetsen",
        "Pause or resume": "Pauzeer of hervat",
        "Next video": "Volgende video",
        "Previous video": "Vorige video",
        "Drag Velieko to Applications first, then you can turn this on.": "Sleep Velieko eerst naar Programma's, dan kun je dit aanzetten.",
        "Tip: drag Velieko to Applications so everything keeps working.": "Tip: sleep Velieko naar Programma's, dan blijft alles werken.",
        // Menu
        "Open Velieko…": "Open Velieko…",
        "Settings…": "Instellingen…",
        "Show or hide wallpaper": "Toon of verberg wallpaper",
        "Mute sound": "Demp geluid",
        "Check for updates…": "Zoek naar updates…",
        "Update to %@…": "Bijwerken naar %@…",
        "Update now": "Nu bijwerken",
        "Downloading the new version…": "Nieuwe versie downloaden…",
        "The update did not work; you can download it yourself.": "Bijwerken is niet gelukt; je kunt hem zelf downloaden.",
        "You have version %@. Velieko restarts for a moment; your wallpapers and settings are kept.": "Je hebt versie %@. Velieko start even opnieuw op; je wallpapers en instellingen blijven bewaard.",
        "Pause or resume (%@)": "Pauzeer of hervat (%@)",
        "Next video (%@)": "Volgende video (%@)",
        "Previous video (%@)": "Vorige video (%@)",
        "Quit Velieko": "Stop Velieko",
        "Edit": "Wijzig", "Cut": "Knip", "Copy": "Kopieer", "Paste": "Plak", "Select All": "Selecteer alles",
        "Playing": "Actief",
        "Paused": "Gepauzeerd",
        "Paused: %@": "Gepauzeerd: %@",
        "screen locked": "scherm vergrendeld", "on battery": "op batterij", "app fills the screen": "app vult het scherm",
        "other app in use": "andere app in gebruik", "other app plays sound": "andere app maakt geluid",
        "away": "afwezig", "by you": "door jou",
        "Window": "Venster", "Minimize": "Minimaliseer", "Close": "Sluit",
        // Updates
        "Velieko %@ is available": "Velieko %@ is beschikbaar",
        "You have version %@. Download the new one and drag it to Applications; your settings are kept.": "Je hebt versie %@. Download de nieuwe en sleep hem naar Programma's; je instellingen blijven bewaard.",
        "Go to download": "Naar download",
        "Later": "Later",
        "You have the latest version": "Je hebt de nieuwste versie",
        "Could not check for updates": "Kon niet naar updates zoeken",
        "Check your internet connection and try again later.": "Controleer je internetverbinding en probeer het later opnieuw.",
        // Messages
        "Choose a video first to switch between videos": "Kies eerst een video om te kunnen wisselen",
        "Add more videos to switch between them": "Voeg meer video's toe om te kunnen wisselen",
        "Now playing: %@": "Nu: %@",
        "Velieko stopped unexpectedly a few times, so it started with a simple wallpaper. Choose yours again.": "Velieko stopte een paar keer onverwacht en is gestart met een eenvoudige wallpaper. Kies opnieuw de jouwe.",
        "Your settings were damaged and have been restored from a backup.": "Je instellingen waren beschadigd en zijn hersteld uit een reservekopie.",
        "File not found: %@": "Bestand niet gevonden: %@",
        "This video doesn't play, so you see a template for now: %@": "Deze video speelt niet af, daarom zie je even een sjabloon: %@",
        "Could not make the lock screen picture": "Lockscreen-beeld kon niet worden gemaakt",
        "macOS has no moving wallpapers ready on this Mac yet": "macOS heeft nog geen bewegende wallpapers klaarstaan op deze Mac",
        "Changing the lock screen or screen saver…": "Lockscreen of screensaver wordt gewisseld…",
        "The lock screen or screen saver could not be changed. Velieko tries again later.": "Lockscreen of screensaver aanpassen lukte niet. Velieko probeert het later opnieuw.",
        "Lock screen and screen saver are ready": "Lockscreen en screensaver zijn klaar",
        "The macOS setting could not be changed": "De macOS-instelling kon niet worden aangepast",
        // Adding and sharing
        "Choose one or more videos or photos": "Kies een of meer video's of foto's",
        "Adding…": "Toevoegen…",
        "Saving…": "Bewaren…",
        "macOS can't play %@. Use an .mp4 or .mov video.": "macOS kan %@ niet afspelen. Gebruik een .mp4- of .mov-video.",
        "Added. Click Save to use it.": "Toegevoegd. Klik op Bewaar om hem te gebruiken.",
        "Could not add %@": "Kon %@ niet toevoegen",
        "No supported video or photo found": "Geen ondersteunde video of foto gevonden",
        "Paste a link or share code": "Plak een link of deelcode",
        "Open": "Open",
        "Add this wallpaper?": "Deze wallpaper toevoegen?",
        "Add “%@”?": "“%@” toevoegen?",
        "You see it in the preview first; nothing changes until you save.": "Je ziet hem eerst in het voorbeeld; er verandert niets tot je bewaart.",
        "The video is downloaded from %@ (1 GB at most).": "De video wordt gedownload van %@ (maximaal 1 GB).",
        "Download": "Download",
        "Downloading…": "Downloaden…",
        "Link copied": "Link gekopieerd",
        "Share code copied": "Deelcode gekopieerd",
        "Saved as %@": "Bewaard als %@",
        "Invalid share code": "Ongeldige deelcode",
        "Invalid link": "Ongeldige link",
        "This was made with a newer version of Velieko": "Dit is gemaakt met een nieuwere versie van Velieko",
        "This .lwp file can't be opened: %@": "Dit .lwp-bestand kan niet worden geopend: %@",
        "Download failed: %@": "Download mislukt: %@",
        "The file is larger than 1 GB": "Het bestand is groter dan 1 GB",
        "Only videos (.mp4, .mov, .m4v) and .lwp files are supported": "Alleen video's (.mp4, .mov, .m4v) en .lwp-bestanden worden ondersteund",
        "File error: %@": "Bestandsfout: %@",
        "empty file": "leeg bestand", "manifest.json is missing": "manifest.json ontbreekt",
        "manifest.json is invalid": "manifest.json is ongeldig", "invalid video path": "ongeldig videopad",
        "the file can't be read": "het bestand is niet leesbaar", "not a zip file": "geen zip-bestand",
        "too many files": "te veel bestanden", "invalid path in the file": "ongeldig pad in het bestand",
        "a macOS tool is missing": "een hulpprogramma van macOS ontbreekt", "packing or unpacking failed": "in- of uitpakken mislukt"
    ]
}
