# Velieko: techniek en ontwikkeling

Een macOS-app die een geanimeerde achtergrond of je eigen video's als live wallpaper toont. De app staat alleen in de menubalk (golf-icoon), niet in het Dock (`LSUIElement`).

## Wat zit erin

- **Eerst zien, dan bewaren**: wat je kiest, zie (en hoor) je eerst in het voorbeeld. Pas bij **Save** verandert het bureaublad. Het voorbeeld staat stil als je het niet ziet.
- **Sjablonen**: zestien live wallpapers. Elf naadloze videolussen zonder geluid in `Resources/LiveVideos/` (hooguit 1440p, 30 beelden per seconde, HEVC), de bewegende foto `Bosweg` en vier getekende: `Mountain Day`, `Desert Dunes`, `Calm Sea` en `Colour Waves` (`LandscapeLayer` met `scene`; zee en kleurgolven schommelen met een `transform.translation.x`-animatie, dus de window server doet het werk en de app gebruikt geen CPU). `Zwart gat` heeft id `space`: zonder zijn video tekent hij sterren, zodat het standaardsjabloon altijd werkt. Bronnen en licenties staan in de README. **Let op**: Pexels, Pixabay en Coverr verbieden losse wallpapers, dus gebruik die niet; CC0, publiek domein en NASA mogen wel.
- Vervallen sjablonen staan in `Resources/Oude sjablonen/`; instellingen en deelcodes die ze gebruiken, krijgen automatisch het best passende nieuwe sjabloon (`replacements` in `Templates.swift`).
- **Geanimeerde visuals**: vloeiende Core Animation-gradiëntachtergrond, geschaald naar elk schermformaat.
- **Videobibliotheek / playlist**: voeg meerdere video's toe (via de knop of door ze gewoon in het venster te **slepen**), kies de actieve video en verwijder ze weer. De app kopieert je video's naar `~/Library/Videos/Velieko`.
- **GIF's** (`GIFMovie.swift`): een bewegende GIF wordt bij het toevoegen een H.264-video (30 beelden per seconde, korte GIF's herhaald tot minstens 6 s). Past de vorm niet bij het scherm (meer dan 12% verschil), dan staat de GIF heel in het midden op een donkere, vervaagde kopie. Een GIF van één beeld wordt een foto.
- **Vlot klikken**: schakelaars worden niet opnieuw gebouwd na een klik (de kop boven de video's en de aan/uit-knop blijven hetzelfde object), en kleine sjabloonplaatjes worden onthouden en buiten de hoofdthread geladen. `SelfTest` meet hoe lang de app na elke klik bezig is (`stall`).
- **Eén Velieko tegelijk** (`SingleInstance`): start er een tweede (bijv. uit Downloads terwijl die in Programma's draait), dan opent die het venster van de eerste en stopt. Met `--background` (bij inloggen) stopt hij stil. Een update start pas als de oude gestopt is.
- **Plekken van Apple** (`SystemVideoController.candidates()`): het bewegende lockscreen leent een nummer uit Apple's lijst `aerials/manifest/entries.json` van díe Mac. Eerst onze vaste vier ("Mac Yellow" e.d.) als die erin staan, dan nummers die niet in Apple's shuffle meedoen, dan de rest. Een ander macOS heeft een andere lijst; een onbekend nummer toont niets.
- **Terugvallen**: lukt het bewegende lockscreen na drie pogingen niet, dan toont het lockscreen een stilstaand plaatje (`stillLockFor`) en zegt het venster dat. Bij de volgende keer Bewaar probeert Velieko het opnieuw.
- **Bewegend lockscreen** staat vanaf 1.0.3 standaard aan. Staat het uit, of kan deze Mac het nog niet (geen map `aerials/videos`, macOS 13), dan zegt het paneel van het lockscreen dat, met een knop.
- **Trimmen per video**: start- en eindslider met tijdlabels (m:ss), onthouden per video.
- **Volume per video**: 0% is stil. Tijdens het schuiven hoor je het voorbeeld en is het bureaublad even stil. Nieuwe video's beginnen stil. Alles dempen kan in de menubalk en bij Settings.
- **Snelheid per video**: 0,25×–2×.
- **Automatisch wisselen**: laat de afspeellijst elke 1/5/10/15/30/60 minuten wisselen, optioneel in willekeurige volgorde. Alleen voor het bureaublad (het hoofdscherm en schermen die het volgen). Niet aangevinkt staat in `skipped`; `turns` is wat meedoet. Een sjabloon kiezen zet het wisselen uit. **Per dagdeel** (`rotationByDayPart`) wisselt alleen als het ochtend, middag, avond of nacht wordt (`DayFit`): de beurten worden gesorteerd op hoe licht hun plaatje is, de nacht krijgt het donkerste kwart en de middag het lichtste; met **Wanneer** (`VideoItem.when`, `DayChoice`) zet je er zelf een vast op een dagdeel; een zelf gekozen wallpaper blijft tot het volgende dagdeel. **Op vaste tijden** (`rotationAtTimes`, `VideoItem.startMinute`, `TimeTable`): elke beurt komt vanaf zijn eigen tijd (per half uur) en blijft tot de volgende tijd; voor de eerste tijd van de dag de laatste van gisteren. Bij het aanzetten krijgt elke beurt zonder tijd er een, verspreid over de dag vanaf 08:00. Een timer telt niet door in de slaapstand, dus na het wakker worden kijkt `checkTime` opnieuw. **Elk scherm** (`rotationEveryScreen`, alleen met meer schermen): `spreadTurns` geeft elk ander scherm de volgende in de beurten; een scherm dat uit staat of een sjabloon toont blijft zo.
- **Per plek** (`Places.swift`): elk scherm, het lockscreen en de screensaver tonen elk één wallpaper of niets van Velieko (`WallpaperSettings.choice(at:)` en `set(_:at:)`). Lockscreen en screensaver hebben altijd een eigen keuze en veranderen dus nooit mee met het bureaublad; `pinSystemPlaces()` legt die vast voor instellingen van 1.0.1 en ouder, waar ze het hoofdscherm konden volgen. Schermen worden onthouden op hun vaste UUID.
- **Regels**: per situatie (andere app in gebruik, andere app maakt geluid, app vult het scherm, batterij, energiebesparingsstand, vergrendeld, 10 minuten weg) kies je doorspelen, dempen of pauzeren, en op batterij en in de energiebesparingsstand ook sparen (dat laatste staat standaard op sparen; macOS meldt de wissel zelf, dus zonder timer). Wordt de Mac heet (`thermalState` serious of critical), dan speelt hij altijd het lichtste profiel. Handmatig pauzeren/hervatten kan altijd.
- **Regels per app** (`AppRule`): pauzeren, dempen of doorspelen als je een app gebruikt of zolang hij open is. De regel voor de app op de voorgrond gaat voor de algemene regels over andere apps; batterij, vergrendeld en afwezig blijven gelden.
- **Kwaliteit**: drie profielen (Batterij 1080p/24, Gebalanceerd 1440p/30, Kwaliteit origineel) of eigen waarden. Van een zwaardere video maakt `VideoOptimizer` één keer een lichtere kopie in `~/Library/Caches/Velieko/Lighter videos`; het origineel speelt tot die klaar is en verandert nooit.
- **Mountain Day** (`DayCycle.swift`) volgt de klok met vaste dagdelen (6, 12, 18 en 22 uur). Het beeld of de film voor lockscreen en screensaver wordt per dagdeel opnieuw gemaakt (`followTime`). Het dagplan en het daglicht over andere wallpapers uit 0.9 zijn vervallen; die code staat in `Resources/Oude sjablonen/dagplan-0.9`.
- **Eigen foto's**: een `VideoItem` met een `.jpg`, dus kiezen, wisselen, delen en per plek instellen werkt hetzelfde als bij video's. Een toegevoegde foto wordt verkleind tot hooguit 3840 pixels en zonder GPS en andere verborgen gegevens bewaard. De effecten staan in `ParticleLayers.swift`.
- **Opstarten bij inloggen**: schakelaar in de app (schrijft `~/Library/LaunchAgents/io.github.catelixs.velieko.plist`, start met `--background`).
- **Globale sneltoetsen** (werken overal, zonder extra rechten):
  - `⌃⌥⌘P` — pauzeren / hervatten
  - `⌃⌥⌘→` — volgende video
  - `⌃⌥⌘←` — vorige video
- **Show on**: knoppen naast het voorbeeld voor bureaublad (of elk scherm), lockscreen en screensaver. Het lockscreen is standaard een stilstaand beeld; bewegend kan ook (bij Settings, experimenteel, zie hieronder).
- **Screensaver**: bij Settings kies je na hoeveel minuten hij start en probeer je hem met **Try it now**.
- **Multi-monitor**: één wallpaper-venster per scherm.
- **Delen en importeren**: deel een wallpaper als code, link of `.lwp`-pakket en importeer dat bij een ander (ook offline via AirDrop, mail of USB).
- **Eigen icoon**: een beeldscherm waar een felgekleurde "live" golf/ribbon doorheen stroomt (Finder) en drie golven in de menubalk.

## Het venster

Twee tabs: **Wallpaper** (voorbeeld, opties, plekken en alle wallpapers) en **Settings** (de app zelf; de minder gebruikte opties zitten achter **More options**).

- `SettingsWindowController.draft` is een kopie van de instellingen `place` de plek waarvoor je kiest en `picked` de wallpaper in het voorbeeld. Eerst de plek, dan één klik op een wallpaper: die komt alleen op die plek. Elke `PlaceButton` toont een plaatje van zijn wallpaper, zodat je ziet wat je verandert. De tab Wallpaper verandert alleen die kopie; `save()` zet hem in `VideoStore` (via `takeWallpaper(from:)`) en `cancel()` gooit hem weg. Alle plekken worden samen bewaard, dus je kunt ze na elkaar kiezen. Wisselt de wallpaper intussen vanzelf, dan blijft staan waar je mee bezig bent.
- Settings werkt direct, zonder Save.
- **Een nieuwe optie toevoegen**: zet een veld in `VideoItem` of `WallpaperSettings`, voeg in `WallpaperTab` één regel toe (`Form.slider`, `Form.toggle` of `Form.menu`) en neem een veld van `WallpaperSettings` ook op in `takeWallpaper` en `hasSameWallpaper`. Voorbeeld, Save en Cancel werken dan vanzelf mee.
- **Thema**: Standard, Blur, Frost & Snow, Space, Aurora, Sunset, Midnight, Blue en Green, elk licht en donker. Sneeuw en sterren staan stil als je het venster niet ziet.

## Talen

Engels is de standaard; bij Settings kies je English, Nederlands of de taal van je Mac. Teksten staan in de code als `L("English text")`. De vertalingen staan in `Localization.swift`, met de Engelse tekst als sleutel. Een taal erbij: een regel in `AppLanguage` en een tabel in `Translations`.

## Delen en importeren

Een gedeelde wallpaper bevat alleen wat de wallpaper zelf beschrijft: sjabloon of video (naam, trimbereik, volume, eventueel een video-URL) en snelheid. Je eigen schermindeling, pauzeregels, opstartinstellingen en UI-instellingen blijven bij het importeren ongewijzigd.

- **Deelcode** `LW1:<base64url>` — klein genoeg voor chat of mail.
- **Deellink** `velieko://share?d=…` — opent de app direct (ook via `open`).
- **`.lwp`-pakket** — zip met `manifest.json` en optioneel `video/<naam>`; te bewaren via de knop, te openen via dubbelklik, slepen of `Open .lwp…`.
- **Remote links** — `velieko://import?url=…` of een gewone `http(s)`-link naar een `.lwp`-pakket of videobestand; de app downloadt na bevestiging (max. 1 GB).
- **Slim importeren** — bij een lokaal pakket of een download wordt de video in je bibliotheek gezet en geselecteerd. Zonder videobestand zoekt de app een bestaande video met dezelfde naam. Alles komt eerst in het voorbeeld; je bureaublad verandert pas na Save.

Beveiliging: alleen `http(s)`, downloadlimiet van 1 GB, bestandsnamen worden opgeschoond, en `.lwp`-pakketten worden gevalideerd (alleen `manifest.json` en `video/…`, geen absolute paden of `..`, maximaal 50 entries) voordat er iets wordt uitgepakt of toegepast. Er wordt niets uitgevoerd.

## Over lockscreen en screensaver

Is **Lock screen** aan, dan zet de app een stilstaand beeld van je wallpaper als systeemachtergrond; het vergrendelscherm toont datzelfde beeld. macOS bewaart de achtergrond per Space, dus andere Spaces volgen zodra je ze opent. Je eigen achtergrond wordt onthouden en teruggezet als je **Lock screen** uitzet.

**Bewegend lockscreen** en **Screensaver** (allebei standaard uit) gaan een stap verder. Een app mag zelf niets over het vergrendelscherm tekenen. Daarom maakt de app een korte video van je wallpaper en laat macOS die zelf afspelen, op de plek van een Apple-video die je niet hebt gedownload. Er wordt niets van Apple overschreven. De app zet op de video het label `SourceURL` dat macOS bij die plek verwacht; zonder dat label haalt macOS zijn eigen video op en vervangt het de onze (zo bleef het lockscreen tot en met 0.7 donker). Een eigen label laat zien dat het bestand nog van ons is; zo niet, dan wordt het opnieuw gemaakt. Bij uitschakelen verdwijnt de video en komt je eigen keuze terug. Apple documenteert dit niet, dus een macOS-update kan het laten stoppen.

Twee dingen die makkelijk weer stuk gaan:

- **De film moet twee tijdlagen hebben** (`SystemMovieFormat`, `kVTCompressionPropertyKey_BaseLayerFrameRate`). Bij ontwaken en na de screensaver laat Apple's speler de film uitlopen, en daarvoor slaat hij beelden over waar geen ander beeld van afhangt. Zonder die lagen (tot en met 1.0.0) geeft de speler bij de eerste keer stoppen `VideoSampleReadingErrors Code=4` en speelt daarna nooit meer: een stilstaand of zwart lockscreen. Controle: in het bestand staat `tscl`.
- **Lange video's worden ingekort** (`LoopFinder`): duurt een video langer dan 60 seconden, dan zoekt de app tussen 15 en 90 seconden waar het beeld weer op het begin lijkt en knipt daar. Zonder herhaling wordt de film 59 seconden. De naad is altijd een overvloei van 1 seconde. Dit geldt alleen voor lockscreen en screensaver; het bureaublad speelt de hele video.
- **Eerst kort, dan heel**: een hele film maken duurt 10 tot 20 seconden. Daarom maakt de app eerst een korte (8 seconden video, 4 seconden getekend), zet die neer en vervangt hem daarna door de hele. Gemaakte films blijven in `system-videos` (de 6 nieuwste); teruggaan naar een eerdere wallpaper is daardoor meteen klaar.
- **Nooit wisselen achter het vergrendelscherm of de screensaver**: daarvoor moet `WallpaperAgent` opnieuw starten. De app wacht tot je ontgrendeld hebt, en kijkt na 4 seconden of macOS de keuze heeft bewaard.

## Bouwen en starten

Je hebt geen volledige Xcode nodig; de Command Line Tools zijn genoeg.

```bash
cd Velieko
./Scripts/build-app.sh
open Velieko.app
```

Of tijdens ontwikkeling: `swift run`.

`Scripts/build-app.sh` bouwt standaard een **universal binary** (Apple Silicon `arm64` + Intel `x86_64`) zodat dezelfde `.app` op elke Mac werkt. Lukt cross-compileren met de plaatselijke toolchain niet, dan valt het script terug op de architectuur van deze Mac. Het script zet de app ad-hoc in elkaar, inclusief icoon, URL-scheme `velieko`, het `.lwp`-bestandstype en `xattr -cr` + codesign.

## Delen met andere Macs

- **Architectuur**: de `.app` is universeel (`arm64` + `x86_64`); controleer met `lipo -archs Velieko.app/Contents/MacOS/Velieko`.
- **Minimale macOS-versie**: macOS 13 (Ventura) of nieuwer; getest op macOS 27.
- **Geen vaste paden of scherm-ID's**: paden worden afgeleid van je thuismap; bij een andere Mac (of andere schermindeling) worden onbekende scherm-ID's en ontbrekende videobestanden zonder fout overgeslagen (video's zonder bestand vallen terug op animated visuals).
- **Installatiebestand**: `./Scripts/make-dmg.sh` maakt `dist/Velieko.dmg`. Zonder Apple Developer-account waarschuwt macOS bij het openen; zie de README. Met een account zet je `SIGN_IDENTITY` en `NOTARY_PROFILE`, dan wordt de app ondertekend en door Apple gecontroleerd.
- **Opstarten bij inloggen** schrijft het pad van de huidige app-locatie in de LaunchAgent; zet je de app op een andere Mac of map, schakel de schakelaar dan daar één keer opnieuw in.

## Zuinig met middelen

De app is nagekeken op onnodig CPU-, geheugen- en schijfgebruik:

- **Pauzeren** pollt alleen wanneer minstens één automatische pauzeregel aanstaat, met een interval van 3 s en tolerantie; de batterijstatus wordt 10 s gecachet en regels worden alleen gecontroleerd als ze aanstaan.
- **Animated visuals** bouwen hun timer/animaties op in `layout()` (werken op elk formaat) en stoppen alles netjes bij afsluiten; Mountain Day wordt één keer per minuut bijgewerkt.
- **Video's** gebruiken geen periodieke tijdwaarnemer meer; trimmen/loopen gebeurt op basis van einde-van-item-meldingen, en bij afsluiten wordt de speler netjes vrijgegeven.
- **Instellingenwijzigingen** bouwen alleen een nieuw wallpaper-venster/player als iets relevant verandert; een wijziging in bijv. pauzeregels of UI-instellingen raakt het wallpaper niet aan.
- **Voorbeeld** pauzeert de previewspeler en animaties zodra het instellingenvenster verborgen, geminimaliseerd of bedekt is.
- **Sneeuw, sterren en lichtdeeltjes** zijn kleine plaatjes die macOS zelf beweegt, op hooguit 30 beelden per seconde. Ze stoppen als het venster verborgen, geminimaliseerd of bedekt is.
- **Geheugen**: zonder open venster gebruikt de app rond 48 MB (gemeten met een video van 1080p). Het venster wordt pas gevuld als je het opent en het voorbeeld laat zijn video los als je het sluit. Een verborgen wallpaper staat stil en maakt geen geluid.
- **Lockscreen-beeld en -video** worden alleen opnieuw gemaakt als de wallpaper echt verandert. Het rekenwerk voor het beeld gebeurt op de achtergrond; de app bewaart enkele recente beelden.

## Als er iets misgaat

- **Beschadigde instellingen**: de app gebruikt de reservekopie `settings-backup.json` en bewaart het kapotte bestand als `settings-damaged.json`.
- **Video speelt niet af**: de app probeert het nog één keer en toont daarna een geanimeerde wallpaper, zodat je geen zwart scherm krijgt.
- **Twee keer achter elkaar gestopt vlak na het starten**: de app start veilig met het getekende sjabloon Bergdag, zonder video. Bewegend lockscreen en screensaver gaan dan uit; je videolijst blijft staan.
- **Terug uit sluimer, vergrendeling of screensaver**: de app kijkt na 1,5 seconde of elke video echt loopt en start hem anders opnieuw (`DesktopWindowController.recover`). Wat tijdens de sluimer misging, telt niet mee als "video speelt niet af".
- **Snel wisselen**: alleen de laatste keuze telt. De film voor lockscreen en screensaver wordt pas gemaakt als je 0,6 seconde niets anders kiest, en een plek van Apple wordt pas bezet als de film klaar is.
- **Lockscreen of screensaver lukt niet**: de app probeert het nog twee keer en daarna opnieuw als het scherm terugkomt. Zolang het niet lukt staat dat onderin het venster; wat er stond blijft staan.
- **Crash**: macOS start de app opnieuw als die via "Open when I log in" is gestart.
- **Slaapstand**: na het ontwaken speelt de wallpaper weer verder.

## Bediening

- Dubbelklik op **Velieko.app**: de app start met een zichtbaar instellingenvenster en een icoon in de menubalk. Nog een keer dubbelklikken opent het venster weer.
- Daarnaast staat er een golf-icoon in de **menubalk** (ook als je het venster sluit).
- **Open Velieko…** (menubalk) opent het venster, **Settings…** (⌘,) meteen de tab Settings.
- **Show or hide wallpaper** schakelt de wallpaper even uit/aan.
- **Pause or resume**, **Next video**, **Previous video** en **Mute sound** staan ook in het menubalk-menu.
- **Quit Velieko** (⌘Q) sluit de app.
- Opstarten op de achtergrond (bijv. via de schakelaar "Open when I log in"): start met argument `--background`.
- Een `.lwp`-bestand of `velieko://`-link openen vanuit Finder of een browser opent de app en toont de wallpaper in het voorbeeld. Voor een download vraagt de app eerst toestemming.

## Bestanden en instellingen

- Instellingen: `~/Library/Application Support/Velieko/settings.json` (oudere versies met één video worden automatisch gemigreerd; nieuwe velden zoals `templateID`, `uiAppearance` en `uiTheme` krijgen nette standaardwaarden; het oude algemene volume en de snelheid gaan naar elke video).
- Videobibliotheek: `~/Library/Videos/Velieko`.
- Stilstaande lockscreen-beelden: `~/Library/Application Support/Velieko/lockscreen-*.png`.
- Bewegend lockscreen/screensaver: `system-video.json` en `wallpaper-index-backup.plist` (je eigen keuze van vóór het inschakelen) in dezelfde map; de video zelf staat in `~/Library/Application Support/com.apple.wallpaper/aerials/videos`.
- Onthouden originele systeemachtergrond: `~/Library/Application Support/Velieko/original-wallpapers.json` (verwijderd zodra de originelen zijn teruggezet).
- Opstarten bij inloggen: `~/Library/LaunchAgents/io.github.catelixs.velieko.plist`.

## Aanpassen

- Kleuren en animatie: `Sources/Velieko/WallpaperView.swift`
- Sjablonen: `Sources/Velieko/Templates.swift`
- Video-afspeelledger (trim/loop/snelheid/pauze): `Sources/Velieko/VideoWallpaperView.swift`
- Venster, concept en Save: `Sources/Velieko/SettingsWindowController.swift`
- Tabs: `WallpaperTab.swift` en `OptionTabs.swift`; bouwstenen: `FormControls.swift`; kaarten: `Gallery.swift`
- Teksten en talen: `Sources/Velieko/Localization.swift`
- UI-thema's, gradienten en themakaarten: `Sources/Velieko/UITheme.swift`
- Eigen aanpassingen boven op een thema (`UILook`: knopkleur, achtergrond, hoeken, vlakken, letters, effect) en de kleur uit de wallpaper (`WallpaperMood`): `Sources/Velieko/Look.swift`; de pagina zelf: `LookTab.swift`. Nieuwe bediening haalt kleur, hoeken en letters uit `Look` (`Look.accent`, `Look.corner()`, `Look.font()`), niet rechtstreeks uit macOS.
- Klok op het bureaublad: `Clock.swift` (`ClockStyle` in de instellingen, `ClockFace` tekent hem in de wallpaper). Eén klok voor alle wallpapers; niet op het lockscreen of in de screensaver.
- Klok achter het figuur en 3D: `Depth.swift`. Vision (macOS 14+) knipt het figuur uit een foto, het gat wordt opgevuld en `MouseFollower` laat de lagen schuiven. Geen of te veel figuren: dan staat de optie uit, met uitleg (`DepthHelp`). Geen figuur maar wel een duidelijke lucht: dan staat het landschap vooraan.
- Uiterlijk van de klok: `ClockDrawing.swift` tekent alles (vijf soorten, omlijning, verloop, achtergrondvlak), `ClockPage.swift` is de bediening op vijf pagina's. Onder "Letters" staat `FontSearchField`: het verbergt lettertypes die niet passen (hoofdletters, accenten en spaties tellen niet mee) en Return kiest het eerste. Op "Plek" staan schuifjes en getallen (`ClockPlaceRow`, procent van het scherm); `ClockFace.putting` verplaatst de datum zonder dat de cijfers verschuiven. Het voorbeeld heeft de vorm van het scherm (`WallpaperTab.fitPreview`), anders klopt de plek niet. Alleen eigen, eenvoudige tekeningen: geen wijzerplaten van Apple of de Zwitserse stationsklok namaken, geen lettertypes meeleveren (die van de Mac zelf gebruiken mag).
- Menu's op de klokpagina's laten een keuze al in het voorbeeld zien als de muis erop staat (`MenuPeek` in `ClockPage.swift`); pas bij klikken verandert het concept.
- "Zoek een match" (experiment): `ClockMatch.swift` meet het plaatje (licht, kleuren, rustige plekken, lucht, waar je naar kijkt via Vision) en geeft een vast aantal stijlen punten voor plek en leesbaarheid. Eerst wordt de hele wallpaper bekeken (`WallpaperTab.study`): negen momenten van een video, of vier tijden van de dag bij getekende sjablonen, plus wat ervoor staat. Daarna tekent `ClockCheck.swift` elk idee echt en meet op elk moment de leesbaarheid, wat er bedekt is en of er een gezicht onder zit; een slecht idee krijgt een andere plek, kleur of achtergrondvlak, of valt af. Geen internet en geen AI-dienst. De test `match` schrijft met `MATCHOUT=<map>` plaatjes weg van de eerste vier ideeën per wallpaper.
- Weer en batterij in de regel boven de klok: `ClockExtras.swift`. Het weer komt van Open-Meteo (gratis voor niet-commercieel gebruik, naam vermelden, geen sleutel), hoogstens eens per half uur. De regel zelf (`ClockFace.front`) staat altijd vooraan; alleen de cijfers gaan achter iets. Offline vraagt Velieko niets (`NuvikoOnline` uit het gedeelde `NuvikoOffline.swift`): het laatste weer blijft een tijdje staan en in de klokinstellingen en bij het zoeken van je plaats staat een oranje melding (`OfflineBar`). Weer online, dan vraagt hij meteen opnieuw. Zoeken naar updates wacht offline ook, en met de hand zegt hij vriendelijk dat je offline bent.
- Koffie (`NuvikoCoffee.swift`, ongewijzigd uit `Nuviko/Shared`): `CoffeeNote` staat onderaan het venster naast Opslaan en gaat opzij zolang er iets niet bewaard is; met het kruisje is hij weg tot de volgende versie. `CoffeeButton` staat altijd onder Instellingen › Over Velieko. Pas een klik op de link gaat online (ko-fi.com/catelixs); niets wordt geteld.
- Klok achter het landschap in een video: `Sky.swift`. Negen momenten van de video worden samengevoegd. Alleen scherpe randen die in al die momenten op dezelfde plek zitten houden de lucht tegen, dus wolken niet; daaruit komt één masker van de lucht (`SkyFinder`); beweegt de camera of is de lucht niet duidelijk, dan is er geen. `VideoSky` bewaart het antwoord in `Library/Caches/Velieko/Skies` (`version` ophogen als `SkyFinder` verandert). In `VideoWallpaperView` is het masker de `mask` van de laag met de klok; er loopt dus geen tweede video. Achter bewegende mensen kan nog niet: dat vraagt een masker per beeld.
- Nuviko Link (`NuvikoLink.swift`, ongewijzigd uit `Nuviko/Shared`) en Velieko's eigen berichten (`VeliekoLink.swift`, functie `wallpaper`, zie `Nuviko/docs/KOPPELING.md`): `io.github.catelixs.velieko.next`, `.previous` en `.pause` zijn alleen opdrachten (hooguit één per seconde). Velieko stuurt `io.github.catelixs.velieko.colours` met vijf hexkleuren van de huidige bureaubladachtergrond, van boven naar onder (`"colours": "#1A2B3C,…"`), als het beeld verandert en als een app `io.github.catelixs.nuviko.hello` vraagt; nooit vaker dan één keer per seconde. Een Velieko in een testmap (`CFFIXED_USER_HOME`) hoort en stuurt alleen berichten met die map als `object`, dus een test verandert nooit de echte achtergrond.
- Zelf aangeven wat vooraan staat: `FrontEditor.swift`. Bij "Achter het landschap" staat **Aanpassen…** voor eigen foto's en video's. Gereedschap: **Penseel** (tekenen of gummen), **Object** (één klik kiest een persoon, dier of ding via Vision `VNGenerateForegroundInstanceMaskRequest`, macOS 14+) en **Toverstaf** (kleuren die op de aangeklikte lijken, met **Tolerantie** en **Alleen wat raakt**), elk met **Toevoegen** of **Weghalen** (Option of de rechterknop wisselt even); zie `FrontTools.swift`. In- en uitzoomen tot 800% met de knoppen, ⌘+/⌘-/⌘0, knijpen of het scrollwiel; twee vingers of de middelste muisknop verschuiven. Ingezoomd blijft het penseel even groot op het scherm en tekent het dus fijner. De klok staat er al achter en donkere randen vallen buiten je scherm. **Analyseer** zet terug wat Velieko zelf vond (ongedaan maken haalt je eigen werk terug). `FrontEdits` bewaart het masker in `Library/Application Support/Velieko/Fronts/<naam>.png` (wit = vooraan, doorzichtig = de klok is te zien; over het hele plaatje) en zet in `Fronts/index.json` welk bestand bij welke wallpaper hoort: `{"version": 1, "fronts": {"<pad van de wallpaper>": "<naam>.png"}}`. Widiko kan dat lezen, zodat widgets achter hetzelfde staan. Een eigen masker gaat voor wat `SkyFinder` of Vision vindt (`VideoSky.find`, `PhotoLayers`), ook bij "Zoek een match" en 3D; is het onveranderd ten opzichte van wat Velieko vond, dan wordt niets bewaard. Weghalen van de foto of video haalt het masker ook weg. De wijziging geldt meteen, zonder **Bewaar**.
- Testen gaat sneller met `swift build -Xswiftc -O --scratch-path .build/fast`: zonder optimalisatie duurt het zoeken van de lucht te lang voor de kliktests.
- Ontwerp in Figma: https://www.figma.com/design/sejiID0qcZCgqp3fb6AfXV
- Delen/importeren (codes, links, `.lwp`, downloads): `Sources/Velieko/Sharing.swift` en `SharingActions.swift`
- Regels voor dempen en pauzeren: `Sources/Velieko/PauseController.swift`
- Kwaliteit en lichtere kopieën: `Sources/Velieko/Quality.swift`
- Sneltoetsen & opstarten bij inloggen: `Sources/Velieko/HotKeys.swift`
- Datamodel & opslag: `Sources/Velieko/VideoStore.swift`
- Icoon: `Scripts/build-icon.swift` + `Scripts/make-icon.sh`
- Bouwen/app-bundel: `Scripts/build-app.sh`
- Stilstaand lockscreen-beeld: `Sources/Velieko/SystemWallpaperController.swift`
- Bewegend lockscreen en screensaver: `Sources/Velieko/SystemVideo.swift`
- Updates: `Sources/Velieko/Updater.swift`
- Herstel na crashes: `Sources/Velieko/Recovery.swift`
- Sneeuw, sterren en lichtdeeltjes: `Sources/Velieko/ParticleLayers.swift`
- Zelftest: `Sources/Velieko/SelfTest.swift`

## Verborgen test- en diagnose-opties

Nuttig voor ontwikkelaars en geautomatiseerd testen:

- `--background` — starten zonder het instellingenvenster te tonen (zoals bij inloggen).
- Alle andere opties hieronder werken **alleen in debug-builds** (`swift build`); de echte app negeert ze, zodat niemand Velieko via een startargument een bestand laat schrijven of een vraag laat overslaan.
- `--tab 0|1` — het venster op een bepaalde tab openen.
- `--snapshot-wallpaper <png>` — stilstaand frame van het gekozen sjabloon opslaan (zelfde renderer als het lockscreen-beeld); optioneel `--snapshot-size 1920x1080`.
- `--diagnostics <json>` — elke seconde een JSON-bestand met de actieve wallpaperstatus schrijven (incl. sjablonen, UI-thema, UI-zichtbaarheid, pauzereden en scherminfo).
- `--import-video <pad>` — video importeren bij het starten.
- `--ui-theme standard|blur|frost|space|aurora|sunset|midnight|blue|green` — UI-thema forceren.
- `--toggle-pause-after <seconden>` — pauze/hervat na N seconden simuleren (mag herhaald worden).
- `--export-share <map>` — deelbestanden (`share.json`, code, link en `share.lwp`) wegschrijven; optioneel `--share-video-url <url>`.
- `--import-share <tekst>` — deelcode of link importeren; `--import-package <pad>` — `.lwp` importeren.
- `--auto-confirm` — vragen overslaan en een import meteen bewaren (alleen voor tests).
- `--two-screens` — doen alsof er twee schermen zijn (alleen in debug-builds).
- `--self-test <rapport>` — klikt alle knoppen, sjablonen, video's en thema's langs en schrijft per onderdeel OK of FAIL (alleen in debug-builds). `SELFTEST=volume` draait één onderdeel. **Let op**: dit wijzigt instellingen en de bureaubladachtergrond; gebruik een aparte testmap via `CFFIXED_USER_HOME`. Met zo'n testmap blijven de echte achtergrond en het achtergrondproces van macOS met rust (`AppInfo.isRealHome`); versies t/m 1.0.3 doen dat nog niet.
- `SELFTEST=stress` — de stresstest (`/stresstest`): honderden klikken, menu's en sneltoetsen vlak na elkaar zonder te wachten, 251 berichten van Widiko, 300 wallpapers, "Toon" 10× bij het zoeken van een plaats en het venster 20× open en dicht. Daarna moet een gewone keuze gewoon werken, zonder oude vensters of spelers en zonder dat het geheugen blijft groeien. De volgorde is willekeurig maar elke keer hetzelfde; met `STRESS_SEED=7` een andere, met `STRESS_STEPS=1500` meer stappen, met `STRESS_ONLY=next,hide` alleen die handelingen en met `STRESS_HOLD=30` blijft de app daarna even open om met `heap`/`leaks` te kijken. Ook met `--two-screens` draaien. Elke handeling krijgt een eigen `autoreleasepool`, net als een klik in de app; anders lijkt alles een lek.

## Beperkingen

- macOS staat niet toe dat een app de systeemachtergrond zelf vervangt; de live wallpaper is een venster op desktop-niveau onder je normale vensters.
- Een bewegend lockscreen en de screensaver gebruiken ongedocumenteerde onderdelen van macOS (zie hierboven); hetzelfde geldt voor het Blur-thema, dat anders terugvalt op de gewone macOS-blur. Daardoor is de app niet geschikt voor de App Store.
- Op het vergrendelscherm stopt een gewone live wallpaper altijd: macOS dekt het bureaublad dan af. De optie "pauzeer bij vergrendeld scherm" bespaart alleen energie.
- De app is ad-hoc gesigned; voor distributie aan anderen heb je een Apple Developer-account en `codesign`/notarisatie nodig.
- De app is niet gesandbox; daardoor kan hij zonder extra rechten je videobestanden kopiëren, de systeemachtergrond wisselen en een LaunchAgent plaatsen.
- Op een Mac zonder Apple Silicon draait de universele app via de `x86_64`-slice (macOS 13+); de app gebruikt geen onderdelen die alleen op één architectuur bestaan.

## Een nieuwe versie uitbrengen

1. Verhoog het versienummer in `Scripts/build-app.sh` (twee plekken: `CFBundleShortVersionString` en `CFBundleVersion`).
2. Voer `./Scripts/make-dmg.sh` uit.
3. Maak op GitHub een release met het versienummer als tag, bijvoorbeeld `v1.0.0`, en voeg `dist/Velieko.dmg` toe. Houd die bestandsnaam aan: de downloadknop en de updatemelding gebruiken de nieuwste release.

De app haalt een nieuwe versie zelf op (`Updater.swift`): hij downloadt `Velieko.dmg` uit de nieuwste release, vergelijkt de SHA-256 die GitHub erbij geeft, controleert handtekening, app-ID en versienummer en zet de app pas daarna op zijn plek. De tag moet dus gelijk zijn aan het versienummer (`v1.0.1` bij `1.0.1`). Lukt het niet, dan opent de downloadpagina.

## Vroegere naam

De app heette tot versie 0.5 LiveWallpaper. Bij de eerste start verhuizen instellingen, video's en het opstartitem vanzelf (`Sources/Velieko/AppInfo.swift`). Oude `livewallpaper://`-links blijven werken.
