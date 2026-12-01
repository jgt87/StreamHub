# Builds what is sent to Copilot. The prompt is as small as the request allows:
#   chat       plain text only (greetings, general questions)
#   assistant  short assistant role + read-only Microsoft 365 rule + how to save a file + location
#   project    short role + compact action description + rules + project context
#   coding     same as project with a developer role
#   mixed      coding plus the Microsoft 365 rule (code that works with mail/calendar/chats)
# Work on files also gets case-specific modules (Get-PromptModules): the run action when commands
# are allowed, and rules for web apps, moving code, Python, PowerShell and read-only source data.
# Parts already sent in the current chat are not repeated; a later request only adds what it needs.

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'WebFetch.psm1')
Import-Module (Join-Path $PSScriptRoot 'UiKit.psm1')
Import-Module (Join-Path $PSScriptRoot 'WebBuild.psm1')
Import-Module (Join-Path $PSScriptRoot 'Config.psm1')

# Signals for the kind of task (English and common Dutch words).
$script:CodingPattern = '(?i)\b(code|coding|codebase|script|scripts|program|programming|programma|function|functie|class|method|bug|bugs|debug|refactor|compile|build|builds|unit tests?|tests?|api|endpoint|database|sql|html|css|javascript|typescript|python|powershell|c#|java|react|vue|node|npm|dotnet|\.net|app|apps|application|applicatie|repo|repository|git|commit|module|library|package|deploy|cli|component|frontend|backend|server|json|yaml|regex|dashboard|website|webpage|implement|implementeer)\b|\.(ps1|psm1|py|js|ts|tsx|jsx|cs|java|go|rs|html|css|json|ya?ml|sql|sh|cmd|bat)\b'
$script:M365Pattern = '(?i)\b(e-?mails?|mails?|mailbox|inbox|outlook|meetings?|calendar|agenda|appointments?|invit(e|es|ation|ations)|teams|chats?|channels?|onedrive|sharepoint|follow-?ups?|minutes|vergadering(en)?|afspra(ak|ken)|uitnodiging(en)?|berichten|notulen)\b'
$script:ProjectPattern = '(?i)\b(files?|folders?|project|documents?|notes|csv|excel|xlsx|spreadsheet|data|report|readme|summary|summaries|bestand(en)?|map|rapport|samenvatting|source)\b|(^|\s)@[\w.]'

# Case-specific rule modules: request words, or what the project contains (Context.Traits).
$script:WebPattern = '(?i)\b(html|css|scss|website|web ?app|web ?page|landing page|frontend|front-end|react|vue|svelte|angular|tsx|jsx|javascript|typescript|component|stylesheet|dashboard|webpagina)\b|\bCORS\b|file://|origin ''null'''
$script:MovePattern = '(?i)\b(move|moving|split|extract|separate|refactor|offload|reorgani[sz]e|restructure|verplaats|splits|scheid|herstructureer)\b'
$script:PythonPattern = '(?i)\b(python|pip|django|flask|pandas|pytest)\b|\.pyw?\b'
$script:PowerShellPattern = '(?i)\b(powershell|pester|cmdlets?)\b|\.ps[md]?1\b'
$script:RunbookPattern = '(?i)\b(runbooks?|draaiboek(en)?)\b'
$script:FixPattern = '(?i)\b(fix|fixes|fixing|repair|solve|debug|repareer|herstel|los .{0,20} op)\b'
$script:TestPattern = '(?i)\b(tests?|testing|unit ?tests?|pester|pytest|jest|vitest|spec|specs)\b'
$script:SecurityPattern = '(?i)\b(login|log ?in|sign ?in|auth|authentication|passwords?|tokens?|api ?keys?|secrets?|sql|query|queries|database|user input|forms?|uploads?|cookies?|sessions?|permissions?|encrypt|xss|injection|sanitize|wachtwoord)\b'
$script:JsPattern = '(?i)\b(javascript|typescript|node(\.?js)?|npm|react|vue|svelte|angular)\b|\.(m?js|cjs|jsx?|tsx?)\b'
# Presentations, English and Dutch: the deck outline rules (rules/deck.md). Not "slide" alone (a slide-in menu).
$script:DeckPattern = '(?i)\b(presentations?(?!\s+(layer|logic|components?|models?))|presentaties?|slide ?decks?|decks?|slides|powerpoints?|pptx|dia''s|diapresentaties?)\b'
$script:OfficePattern = '(?i)\b(word|powerpoint|excel)[ -]?(document|doc|file|bestand|presentation|presentatie|deck|workbook|sheet)s?\b|\b(docx?|pptx?|xlsx?|slide ?decks?|slides)\b|\.(docx?|pptx?|xlsx?|pdf)\b|\b(pdfs?|pdf[ -]?(file|document|bestand)s?)\b'
$script:DataPattern = '(?i)\b(csv|tsv|excel|xlsx|xls|spreadsheets?|data ?files?|import (the )?data|export (the )?data|parse|parsing|columns?|rows?)\b|\.(csv|tsv|xlsx?)\b'
$script:BigTaskPattern = '(?i)\b(build|create|make|develop)\s+(an?|the|my|me an?|me the)?\s*(new\s+)?(app|application|website|web ?site|tool|dashboard|portal|system|game)\b|\b(multiple|several|all the) (pages|screens|features|parts)\b|\bfrom scratch\b'
$script:ScriptPattern = '(?i)\b(scripts?|automat\w*|schedul\w*|chains?|cron|task scheduler|batch job)\b|scripts/'
# A PowerShell app with a window (WPF): the request says so, or the project has a .xaml file.
$script:PsGuiPattern = '(?i)\b(gui|wpf|winforms|windows forms|xaml|desktop app|window app|form app|venster|schermapp)\b|\b(window|form|dialog|venster|scherm)\b[^.\n]{0,60}\b(powershell|ps1)\b|\b(powershell|ps1)\b[^.\n]{0,60}\b(window|form|gui|dialog|venster|scherm)\b'
$script:UiPattern = '(?i)\b(ui|ux|user interface|layout|screens?|responsive|accessib\w*|a11y|loading state|empty state|design)\b'
# A request to review the design of the interface (prompts/rules/designreview.md).
$script:DesignReviewPattern = '(?i)\b(design ?review|review (the |my |this |our )?(design|ui|interface|layout|pages?|screens?|dashboard)|(ontwerp|design) ?(review|beoordel\w*)|beoordeel (het |de )?(ontwerp|interface|pagina\w*))\b'
$script:HttpPattern = '(?i)\b(apis?|rest|endpoints?|http|https|fetch|invoke-restmethod|invoke-webrequest|webhooks?|requests?|rate limit)\b'
$script:CSharpPattern = '(?i)c#|\b(csharp|dotnet|\.net|asp\.net|blazor|wpf|winforms)\b|\.(cs|csproj|sln)\b'
$script:ReactPattern = '(?i)\b(react|jsx|tsx|use(State|Effect|Memo|Callback|Ref|Context)|next\.?js)\b'
$script:PrismaPattern = '(?i)\bprisma\b|schema\.prisma'
$script:PrivacyPattern = '(?i)\b(personal data|pii|privacy|gdpr|avg|customer data|employee data|e-?mail addresses|phone numbers|persoonsgegevens)\b'
$script:BatchPattern = '(?i)\b(batch ?(file|script)s?|cmd ?files?)\b|\.(cmd|bat)\b'
# Requests that build or change code get the code quality rules (rules/quality.md), once per chat.
$script:BuildPattern = '(?i)\b(build\s+(a|an|me|the|new|it)|create|add|implement|make|write|develop|extend|refactor|rewrite|clean ?up|improve|feature|component|module|function|class|page|app|tool|script|bouw|maak|voeg|schrijf|verbeter)\b'
# Requests for online information (with Get-NamedSites: a website or address in the request).
$script:WebLookupPattern = '(?i)\b(online|on the (web|internet)|internet|websites?|web ?pages?|web ?sites?|look (it |this |that )?up|latest (version|release)s?|release notes|documentation|docs (for|of)|price ?lists?|pricing|exchange rates?|news (about|on)|wikipedia)\b|https?://|\bwww\.'

# In a project with code, these make a request work on the code even without a coding word
# (English and Dutch): asking for a change, naming a part of an app, reporting an error, or asking
# how or why the code does something.
$script:ChangePattern = '(?i)\b(add|apply|upgrade|change|make|fix|update|remove|delete|rename|move|create|build|improve|implement|replace|refactor|rewrite|convert|split|extract|clean ?up|tidy|restyle|style|center|centre|align|resize|hide|show|enable|disable|translate|optimi[sz]e|speed up|set up|configure|connect|integrate|support|allow|prevent|validate|sort|filter|redesign|polish|voeg|maak|verander|wijzig|pas .{0,20} aan|verwijder|hernoem|verplaats|bouw|verbeter|vervang|zet|toon|verberg|repareer|herstel)\b'
# A short go-ahead for what Copilot proposed (Get-TaskIntent): at most six more words after it, no question.
$script:GoAheadPattern = '(?i)^\s*(?:(?:ok(?:ay)?|yes|yep|sure|ja|oke|prima|top)[,.!\s]+)?(?:please[,\s]+)?(?:go ahead|do it|do that|do so|please do|proceed|go for it|make it so|apply (?:it|that|this|them)|implement (?:it|that|this|them)|build (?:it|that|this)|ga je gang|ga maar|doe (?:het|dat|maar)|voer (?:het |dat |maar )?uit|pas (?:het|dat) (?:maar )?toe)\b(?:[\s,]+[^\s?]+){0,6}[.!\s]*$'
$script:AppPartPattern = '(?i)\b(ui kit|uikit|kit|button|buttons|page|pages|header|footer|menu|navbar|nav ?bar|sidebar|side ?panel|layout|styles?|styling|colou?rs?|fonts?|forms?|input|inputs|fields?|table|tables|chart|charts|graph|modal|popup|dialog|toggle|dark mode|light mode|theme|icons?|images?|logo|links?|scroll|responsive|mobile|screen|view|tabs?|cards?|grid|columns?|rows?|animation|hover|click|clicks|clicking|clicked|login|search bar|dropdown|knop|knoppen|kleur|lettertype|pagina|scherm|tabel|grafiek|formulier|menu)\b'
$script:ProblemPattern = '(?i)\b(error|errors|exception|crash|crashes|crashing|broken|bug|doesn.?t work|does not work|not working|isn.?t working|fails|failing|stack ?trace|undefined|null|NaN|404|500|wrong|incorrect|slow|freezes|does nothing|nothing happens|doet niets|gebeurt niets|werkt niet|kapot|foutmelding|fout)\b'
$script:CodeQuestionPattern = '(?i)\b(why|how does|how do|how is|what does|where is|where are|which file|explain|waarom|hoe werkt|wat doet|waar staat|leg uit)\b'
$script:CodeFileExt = '(?i)\.(ps1|psm1|psd1|py|pyw|js|mjs|cjs|jsx|ts|mts|tsx|vue|svelte|html?|css|scss|less|cs|java|kt|go|rs|rb|php|sh|cmd|bat|sql|c|cpp|h|hpp|swift|dart|lua)$'

function Test-NamesProjectFile {
    <# Whether the text names one of the project's files (as name.ext or its name without the
       extension, at least 4 characters, e.g. "the navbar" for components/Navbar.tsx). #>
    param([string]$Text, [string[]]$Paths)
    if (-not $Text -or -not $Paths) { return $false }
    $words = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($m in [regex]::Matches($Text, '[\w.-]{4,}')) { [void]$words.Add($m.Value.Trim('.', '-')) }
    foreach ($p in $Paths) {
        $name = ($p -split '/')[-1]
        $stem = [IO.Path]::GetFileNameWithoutExtension($name)
        if ($words.Contains($name) -or ($stem.Length -ge 4 -and $stem -notmatch '^(index|main|readme|agents|package|config|style|styles|utils?|app|test|tests)$' -and $words.Contains($stem))) { return $true }
    }
    $false
}

function Get-ProjectTraits {
    <# What a project contains, from its file paths: code (any source file), web, python,
       powershell, source. #>
    param([string[]]$Paths)
    $t = New-Object System.Collections.Generic.List[string]
    if (@($Paths | Where-Object { $_ -match $script:CodeFileExt -and $_ -notmatch '(?i)^source/' }).Count) { $t.Add('code') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.(html?|css|scss|less|jsx?|mjs|tsx?|vue|svelte)$|(^|/)package\.json$' }).Count) { $t.Add('web') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.pyw?$|(^|/)requirements\.txt$|(^|/)pyproject\.toml$' }).Count) { $t.Add('python') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.ps[md]?1$' }).Count) { $t.Add('powershell') }
    if (@($Paths | Where-Object { $_ -match '(?i)^source/' }).Count) { $t.Add('source') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.(m?js|cjs|jsx?|tsx?)$' -and $_ -notmatch '(?i)(^|/)(node_modules|dist|build)/|\.min\.js$' }).Count) { $t.Add('javascript') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.(cmd|bat)$' }).Count) { $t.Add('batch') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.(csv|tsv|xlsx?)$' }).Count) { $t.Add('data') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.(cs|csproj|sln)$' }).Count) { $t.Add('csharp') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.(docx?|pptx?|xlsx?|docm|pptm|xlsm|pdf)$' }).Count) { $t.Add('office') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.(jsx|tsx)$' -and $_ -notmatch '(?i)(^|/)node_modules/' }).Count) { $t.Add('react') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.prisma$' -and $_ -notmatch '(?i)(^|/)node_modules/' }).Count) { $t.Add('prisma') }
    if (@($Paths | Where-Object { $_ -match '(?i)\.Tests\.ps1$|(^|/)test_[^/]+\.py$|_test\.py$|\.(test|spec)\.[cm]?[jt]sx?$|(^|/)(tests?|__tests__)/' }).Count) { $t.Add('tests') }
    $t.ToArray()
}

$script:ReactWithNpm = '- Building React here: use Vite with base: ''./'' in vite.config, so the built app (dist/index.html) also opens from a subfolder address; build with npm run build. Do not start a development server (npm run dev, vite, npm start): the user cannot run one. The user opens the built app from the helper program.'
$script:ReactBuiltIn = '- This computer has no Node.js or npm, so the helper program builds React and TypeScript apps itself (its built-in builder, in Edge): the app starts at src/main.tsx (or .jsx, .ts, .js) and imports its own files and CSS; the only packages are react, react-dom/client and react/jsx-runtime. index.html at the project root loads dist/app.css and <script src="dist/app.js"></script> (a classic script, no type=module), so the page also opens from disk. The helper program builds dist/ after every change and sends you its errors and TypeScript type errors; never write dist/ yourself, and never run npm, npx, vite or tsc.'
$script:ReactWithoutNpm = '- This computer has no Node.js or npm, so a React app (or any npm package, bundler or build step) cannot be built here. Build the page with plain HTML, CSS and JavaScript instead, unless the user asks to install Node.js first.'

function Test-ToolInstalled([string]$Name) {
    <# A program on PATH (not the Store's WindowsApps stubs). #>
    [bool](Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Where-Object { $_.Source -notmatch '\\WindowsApps\\' } | Select-Object -First 1)
}

function Get-EnvironmentText {
    <# What can run on this computer, for what Copilot does and what it suggests to the user
       (prompts/rules/environment.md, filled in here): the tools that are there (the Store's
       python.exe stub does not count) and the rules the helper program enforces on commands, web
       reads and installs, so Copilot does not plan around something that will be refused. Looked up
       once per run, again when PATH changed (a tool installed from Settings > This computer). #>
    if ($script:EnvText -and $script:EnvPath -eq $env:Path) { return $script:EnvText }
    $script:EnvPath = $env:Path
    $tools = [ordered]@{ python = 'python'; node = 'node'; npm = 'npm'; dotnet = 'dotnet (.NET SDK)'; git = 'git' }
    $have = New-Object System.Collections.Generic.List[string]; $miss = New-Object System.Collections.Generic.List[string]
    foreach ($k in $tools.Keys) {
        if (Test-ToolInstalled $k) { $have.Add($tools[$k]) } else { $miss.Add($tools[$k]) }
    }
    $machine = "Windows PowerShell 5.1 and Edge$(if ($have.Count) { "; also $($have -join ', ')" })." +
        $(if ($miss.Count) { " Not installed: $($miss -join ', ')." } else { '' })
    $packages = if (Test-ToolInstalled 'npm') { 'Except npm packages in package.json: the helper program offers their install.' } else { 'No npm here: no packages, bundlers or build steps.' }
    $tests = New-Object System.Collections.Generic.List[string]
    if (@(Get-Module -ListAvailable -Name Pester -ErrorAction SilentlyContinue).Count) { $tests.Add('Pester (NAME.Tests.ps1)') }
    if (Test-ToolInstalled 'node') { $tests.Add('node --test (NAME.test.js)') }
    if (Test-ToolInstalled 'python') { $tests.Add('python -m unittest (test_NAME.py)') }
    $testText = if ($tests.Count) { "$($tests -join ', ')." } else { 'no test runner here.' }
    $f = Join-Path (Split-Path -Parent $PSScriptRoot) 'prompts\rules\environment.md'
    $t = if (Test-Path -LiteralPath $f) { ([IO.File]::ReadAllText($f)).Trim() } else { '- This computer: {MACHINE}' }
    $script:EnvText = $t.Replace('{MACHINE}', $machine).Replace('{PACKAGES}', $packages).Replace('{TESTS}', $testText)
    $script:EnvText
}

# A request for a look of the person's own (a follow-up that changes how something looks): words for a
# look (colour, size, shape, font, effects, a colour name) plus a word that asks for a change. "look"
# counts as the noun (the look, a new look) or with how it looks (look better), never as the verb of
# look into, look at or look up.
$script:LookWords = '(?i)(\b(gui|ui|user interface|interface|layout|design|appearance|visuals?|styling|look and feel|uitstraling|vormgeving|opmaak|weergave|colou?rs?|kleur(en)?|background|achtergrond|fonts?|lettertype|bold|vet(ter)?|italic|cursief|bigger|larger|smaller|wider|narrower|taller|groter|kleiner|breder|smaller|rounded|round(er)?|ronde?r?|square|vierkant|corners?|hoeken|radius|shadows?|schaduw|borders?|randen?|gradient|verloop|darker|lighter|brighter|donkerder|lichter|feller|spacing|padding|margins?|ruimte|thicker|thinner|dikker|dunner|style|stijl|(the|a|its|this|that|new|modern|clean|fresh|different|overall)\s+look|look(s|ing)?\s+(more|less|better|nicer|good|great|cleaner|clean|modern\w*|nice|like|similar|the same|professional|fresh|off|wrong|bad|dated|old)|uiterlijk|theme|thema|dark mode|donkere modus|light mode|opacity|transparant|transparent|underlined?|onderstreept|uppercase|hoofdletters|size|grootte|blue|red|green|yellow|orange|purple|pink|grey|gray|black|white|navy|teal|blauw|rood|groen|geel|oranje|paars|roze|grijs|zwart|wit)\b|#[0-9a-f]{3,8}\b)'
$script:FeatureAddWords = '(?i)\b(add|adds|new|create|build|implement|introduce|toevoegen|voeg|nieuwe?|bouw|maak een)\b'
$script:LookVerbs = '(?i)\b(make|change|set|use|turn|give|should be|switch|replace|want|instead|more|less|adjust|tweak|restyle|redesign|improve|polish|moderni[sz]e|tidy|maak|verander|wijzig|zet|gebruik|moet|liever|in plaats van|meer|minder|aanpassen|pas(\s+\S+){1,6}\s+aan|verbeter\w*|mooier)\b'

# A report that a page shows its markup or script as text (English and Dutch): the helper program
# then checks the pages itself before the message goes to Copilot (Agent Get-LeakReport).
$script:LeakReportPattern = '(?ix) \b(script|scripts|code|javascript|html|markup|tags?)\b .{0,40} \b(as|like|in)\s(plain\s|raw\s)?text\b
    | \b(shows?|showing|shown|displays?|displayed|visible|appears?|appearing|prints?|printed|renders?|rendered|leak\w*|dumps?|dumped)\b .{0,40} \b(script|scripts|code|javascript|html|markup|tags?)\b
    | \b(script|scripts|code|javascript|html|markup|tags?)\b .{0,40} \b(leak\w*|visible|shown|showing|appears?|appearing|printed|displayed|dumped|readable|on\sthe\s(page|screen|site|dashboard))\b
    | \b(raw|literal|escaped)\s(html|markup|script|code|tags?)\b
    | \b(script|code|html|markup|tags?)\b .{0,40} \b(als\s(platte\s)?tekst|zichtbaar|getoond|te\szien|leesbaar)\b'
# A request about code (add, show me, export ...) with no sign of a leak is not a report.
$script:LeakReportNot = '(?i)\b(add|write|create|make|show me|give me|export|generate|maak|schrijf|voeg|toon mij|laat .{0,12} zien)\b.{0,30}\b(script|code|html|markup|tags?)\b'
$script:LeakReportSign = '(?i)\b(leak\w*|as (plain |raw )?text|als (platte )?tekst|raw|literal|escaped|visible|shown|showing|appears?|appearing|printed|displayed|dumped|readable|zichtbaar|getoond|te zien|leesbaar)\b'

function Test-LeakReport([AllowEmptyString()][string]$Text) {
    <# Whether a message reports that a page shows markup or script as text (not a request to add,
       show or export code). #>
    if (-not $Text) { return $false }
    if ($Text -notmatch $script:LeakReportPattern) { return $false }
    -not ($Text -match $script:LeakReportNot -and $Text -notmatch $script:LeakReportSign)
}

function Test-BuildRequest([string]$Text) {
    # Whether a message asks to build or change something (the pattern that sends the quality rules).
    [bool]("$Text" -match $script:BuildPattern)
}

# A message that asks to change something already there, back or into another form ("change it back
# to a donut", "make the chart a ring again", "switch to", "revert", "zet het terug"): with
# Test-DefendedChoice, the turn sends the request back when Copilot keeps its earlier choice.
$script:ChangeAskPattern = '(?i)\b(change|switch|turn|revert|undo|restore|replace|convert|back to|again|instead|make (?:it|the|them|this|that)|use (?:a|an|the)|verander|wijzig|zet|terug|vervang|maak (?:er|het|de|dit|dat)|weer)\b'

function Test-ChangeAsk([string]$Text) {
    <# Whether a message asks to change something already there (see $script:ChangeAskPattern). #>
    [bool]("$Text" -match $script:ChangeAskPattern)
}

# A follow-up that says the last change did not take effect ("nothing changed", "it still shows the
# old header", "try again", "the change wasn't executed properly"; English and Dutch).
$script:NotAppliedPattern = '(?ix)
    \b(?:nothing\s+(?:has\s+)?(?:happened|changed|is\s+different|shows|moved)|no(?:thing)?\s+(?:has\s+)?changed|no\s+(?:visible\s+)?(?:change|difference)
    |did(?:n.?t|\s+not)\s+(?:change|work|happen|apply|take\s+effect|show(?:\s+up)?)
    |(?:has|have)(?:n.?t|\s+not)\s+(?:changed|worked|been\s+(?:applied|executed|done|changed|made))
    |(?:was|were)(?:n.?t|\s+not)\s+(?:applied|executed|done|changed|made)
    |not\s+(?:executed|applied|working|visible|changed)
    |still\s+(?:the\s+same|shows?|looks?|has|says|a\b|an\b|there|visible)|(?:is|are|stays?)\s+(?:\w+\s+){0,3}?still\b(?!\s+(?:possible|able|allowed|needed|required|supported|valid|okay|ok|fine|working|correct|open|to\b))
    |same\s+as\s+(?:before|it\s+was)|looks\s+(?:exactly\s+)?the\s+same
    |(?:try|do)\s+(?:it\s+)?again
    |(?:i|we)\s+(?:can.?t|cannot|don.?t|do\s+not)\s+see\s+(?:the|any|a|your)\s+(?:change|difference)
    |niets\s+(?:is\s+)?(?:veranderd|gewijzigd)|niet\s+(?:veranderd|aangepast|doorgevoerd|uitgevoerd|zichtbaar|gelukt)
    |werkt\s+(?:nog\s+)?niet|nog\s+steeds|(?:het\s+)?zelfde\s+als\s+(?:eerst|voorheen|daarvoor)
    |probeer\s+(?:het\s+)?(?:nog\s+eens|opnieuw)
    )'

function Test-NotAppliedReport([string]$Text) {
    <# Whether a message reports that the last change did not take effect (see $script:NotAppliedPattern). #>
    [bool]("$Text" -match $script:NotAppliedPattern)
}

function Get-NotAppliedBrief([string]$LastDone, [bool]$HasShot) {
    <# Sent with a message that reports the last change did not take effect (Agent, Test-NotAppliedReport):
       what Copilot claimed, the page as it is now, and the cause first. #>
    $claim = if ($LastDone) { "Your last answer said: `"$(("$LastDone" -replace '\s+', ' ').Trim().Substring(0, [Math]::Min(300, ("$LastDone" -replace '\s+', ' ').Trim().Length)))`". " } else { '' }
    "THE PERSON SAYS YOUR LAST CHANGE DID NOT TAKE EFFECT. ${claim}What they see does not show it$(if ($HasShot) { ' (attached: the page as it looks now)' }). Do not send the same edit again. First find out why it did not show: read the file the page really loads for that part (follow its link and script tags, not the file you expected to be used); look for a later or more specific CSS rule, an inline style or a script that overrides it; check that the selector, class or id matches the markup; check whether the page is built from another file (a build step, a template, a page another script writes, a one-file page's kit or data block) or the change sits in a view the page does not open with. Say in one line what the cause was, then fix it. The helper program compares the page before and after: done is not accepted while no file changed or while the page still looks exactly the same."
}

function Get-NotAppliedRefusal {
    <# Done refused in a turn where the person said the last change did not take effect, and no file changed. #>
    "Done is not accepted yet: no file changed in this message, and the person said the change did not take effect. Find the cause (the file the page really loads, a rule or script that overrides the change, a selector that does not match, a build step or generated page) and change the files so it shows; then send done."
}

function Get-UserFirstMessage {
    <# Sent back when Copilot kept an earlier choice (its own or the helper program's) that the person
       asked to change, defending it as intentional (Agent, Test-DefendedChoice). The request itself
       goes with every message of the turn already (Agent Format-TaskMessage), so it is not repeated. #>
    "You kept what is there instead of making the change the person asked for (the request above). What the person asks comes before any earlier choice, yours or the helper program's, and before the general rules about what to choose: that something was intentional is no reason to keep it. Make the change they asked for now, with action blocks; if it truly cannot be done, say exactly what stops it."
}

function Test-LookRequest {
    <# The message asks to change how something looks (a fixed rule on its words): then the person's
       look wins over the UI kit's for this change (rules/userlook.md, and the kit's look checks rest). #>
    param([string]$Text)
    # A plan being built (the plan card's Build or Continue): only what the person asked counts, not
    # the plan Copilot wrote (which names layout, colours and the like for any feature).
    $m = [regex]::Match("$Text", '(?s)^(?:Build this now|Continue and make the change now)\b.*?\nRequest:\s*(.*?)\r?\n\r?\n(?:Approved plan|What you said you would do):')
    if ($m.Success) { $Text = $m.Groups[1].Value }
    # Words that ask for a new look on their own (restyle the figures, herontwerp de pagina).
    if ($Text -match '(?i)\b(restyle|re-style|redesign|re-design|reskin|herontwerp\w*|restylen)\b') { return $true }
    [bool]($Text -match $script:LookWords -and $Text -match $script:LookVerbs)
}

function Test-LookUnclear {
    <# The look rule cannot tell from the words alone (Copilot settles it, TaskNotes Read-RequestType):
       look words with a build or change word but none of the look verbs ("add a dark mode"), or a look
       request that also adds something ("add a chart and make the bars blue"). A redesign word is clear. #>
    param([string]$Text)
    $m = [regex]::Match("$Text", '(?s)^(?:Build this now|Continue and make the change now)\b.*?\nRequest:\s*(.*?)\r?\n\r?\n(?:Approved plan|What you said you would do):')
    if ($m.Success) { $Text = $m.Groups[1].Value }
    if ($Text -notmatch $script:LookWords) { return $false }
    if ($Text -match '(?i)\b(restyle|re-style|redesign|re-design|reskin|herontwerp\w*|restylen)\b') { return $false }
    if (Test-LookRequest $Text) { return [bool]($Text -match $script:FeatureAddWords) }
    [bool]($Text -match $script:BuildPattern)
}

function Get-PromptModules {
    <# Case-specific parts for work on files, in order. 'actions:run' unless commands are off
       (trait 'nocommands'); 'rules:*' when the request or the project calls for them. #>
    param([AllowEmptyString()][string]$Text, $Context)
    # Once a chat has a concrete file scope, specialist rules follow that scope rather than every
    # language present somewhere in a large repository. Request words still add rules explicitly.
    # Hashtable property access in Windows PowerShell returns a single null item for a missing
    # key, so inspect the key explicitly before deciding whether the scoped values are present.
    $touchedPaths = if ($Context -is [hashtable] -and $Context.ContainsKey('TouchedPaths')) { $Context['TouchedPaths'] } elseif ($Context -and $Context.PSObject.Properties['TouchedPaths']) { $Context.TouchedPaths } else { $null }
    $touchedTraits = if ($Context -is [hashtable] -and $Context.ContainsKey('TouchedTraits')) { $Context['TouchedTraits'] } elseif ($Context -and $Context.PSObject.Properties['TouchedTraits']) { $Context.TouchedTraits } else { $null }
    $paths = if (@($touchedPaths | Where-Object { "$_".Trim() }).Count) { @($touchedPaths) } else { @($Context.Paths) }
    $traits = if (@($touchedTraits | Where-Object { "$_".Trim() }).Count) { @($touchedTraits) } else { @($Context.Traits) }
    $web = ($traits -contains 'web') -or ($Text -match $script:WebPattern)
    $ids = New-Object System.Collections.Generic.List[string]
    if ($traits -notcontains 'nocommands') { $ids.Add('actions:run') }
    $ids.Add('rules:folders')   # where each kind of file goes (Layout.psm1)
    $ids.Add('rules:environment')   # what this computer has installed (Get-EnvironmentText)
    # find and remember: only useful once the project has files.
    if (@($paths | Where-Object { $_ }).Count -or $traits -contains 'code') { $ids.Add('actions:project') }
    if ($web) { $ids.Add('rules:web') }
    # Project setup (ProjectSetup.psm1): the build form the user chose, and live data.
    switch ("$($Context.Build)") { 'single' { $ids.Add('rules:build-single') } 'modular' { $ids.Add('rules:build-modular') } }
    if ($Context.Live) { $ids.Add('rules:build-live') }
    if ($web -or ($Text -match $script:MovePattern)) { $ids.Add('rules:moving') }
    if (($traits -contains 'python') -or ($Text -match $script:PythonPattern)) { $ids.Add('rules:python') }
    if (($traits -contains 'powershell') -or ($Text -match $script:PowerShellPattern)) { $ids.Add('rules:powershell') }
    if ($traits -contains 'source') { $ids.Add('rules:source') }
    if ($Text -match $script:BuildPattern) { $ids.Add('rules:quality') }
    if (($Text -match $script:ProblemPattern) -or ($Text -match $script:FixPattern)) { $ids.Add('rules:debugging') }
    if (($traits -contains 'tests') -or ($Text -match $script:TestPattern)) { $ids.Add('rules:testing') }
    if (($Text -match $script:SecurityPattern) -or ($web -and $Text -match $script:BuildPattern)) { $ids.Add('rules:security') }
    if (($traits -contains 'javascript') -or ($Text -match $script:JsPattern)) { $ids.Add('rules:javascript') }
    if (($traits -contains 'batch') -or ($Text -match $script:BatchPattern)) { $ids.Add('rules:batch') }
    # A question about the code (how, why, where) that asks for no change: answer, do not edit.
    if ($Text -match $script:CodeQuestionPattern -and $Text -notmatch $script:ChangePattern -and $Text -notmatch $script:FixPattern) { $ids.Add('rules:questions') }
    if (($traits -contains 'data') -or ($traits -contains 'source') -or ($Text -match $script:DataPattern)) { $ids.Add('rules:data') }
    if (($traits -contains 'office') -or ($Text -match $script:OfficePattern)) { $ids.Add('rules:office') }
    # A presentation asked for: the deck outline the helper program builds on the user's template (PptxDeck).
    if ($Text -match $script:DeckPattern) { $ids.Add('rules:deck') }
    if (($Text -match $script:BigTaskPattern) -or $Text.Length -gt 600) { $ids.Add('rules:bigtask') }
    if ($Text -match $script:ScriptPattern) { $ids.Add('rules:scripts') }
    if ($Text -match $script:PsGuiPattern -or @($paths | Where-Object { "$_" -match '(?i)\.xaml$' -and "$_" -notmatch '(?i)^styles/kit/' }).Count) { $ids.Add('rules:psgui') }
    $designReview = $Text -match $script:DesignReviewPattern
    if (($web -and ($Text -match $script:AppPartPattern -or $Text -match $script:BuildPattern)) -or ($Text -match $script:UiPattern) -or $designReview) {
        $ids.Add('rules:ui')
        if (Test-UiKitPart 'designRules' (Split-Path -Parent $PSScriptRoot)) { $ids.Add('rules:design') }   # how a good interface behaves (our own short rules)
        if ($designReview) { $ids.Add('rules:designreview') }
        # Build from the UI kit (setting uiKit; the agent adds the kit to the project when this goes out).
        if (Test-UiKitOn (Split-Path -Parent $PSScriptRoot)) { $ids.Add('rules:uikit') }
    }
    elseif ($web -and @($paths) -contains 'styles/kit/tokens.css' -and ($Text -match $script:ChangePattern -or $Text -match $script:FixPattern -or $Text -match $script:BuildPattern) -and (Test-UiKitOn (Split-Path -Parent $PSScriptRoot))) {
        # A project with the UI kit: any change to it may add interface, so the kit's rule goes too.
        $ids.Add('rules:uikit')
    }
    # A change to how something looks, in a project with the UI kit (setting on): the kit first (its part,
    # variant, option or token for that element), the person's own look where it goes beyond the kit.
    if (((Test-LookRequest $Text) -or (Test-LookUnclear $Text)) -and @($paths) -contains 'styles/kit/tokens.css' -and (Test-UiKitOn (Split-Path -Parent $PSScriptRoot))) {
        if ($ids -notcontains 'rules:uikit') { $ids.Add('rules:uikit') }
        if ($ids -notcontains 'rules:userlook') { $ids.Add('rules:userlook') }
    }
    if ($Text -match $script:HttpPattern) { $ids.Add('rules:http') }
    if (($traits -contains 'csharp') -or ($Text -match $script:CSharpPattern)) { $ids.Add('rules:csharp') }
    if (($traits -contains 'react') -or ($Text -match $script:ReactPattern)) { $ids.Add('rules:react') }
    if (($traits -contains 'prisma') -or ($Text -match $script:PrismaPattern)) { $ids.Add('rules:prisma') }
    if (($traits -contains 'source') -or ($Text -match $script:PrivacyPattern)) { $ids.Add('rules:privacy') }
    # Runbook rules: for requests about runbooks, and for messages that name one of the project's runbooks.
    $namesRunbook = @($paths | Where-Object { "$_" -match '(?i)^Runbooks/([^/]+)\.runbook\.md$' -and $Text -match ('(?i)(^|[^\w-])' + [regex]::Escape($Matches[1]) + '($|[^\w-])') }).Count
    if ($Text -match $script:RunbookPattern -or $namesRunbook) { $ids.Add('rules:runbook') }
    # The setup answers (ProjectSetup registry): the kind of app the user chose brings its rules.
    $ans = $Context.Answers
    if ($ans -is [hashtable]) {
        if ("$($ans['appkind'])" -eq 'react' -and -not $ids.Contains('rules:react')) { $ids.Add('rules:react') }
        if ("$($ans['appkind'])" -eq 'desktop' -and -not $ids.Contains('rules:psgui')) { $ids.Add('rules:psgui') }
        if ("$($ans['audience'])" -eq 'sharepoint' -and -not $ids.Contains('rules:sharepoint')) { $ids.Add('rules:sharepoint') }
    }
    # Converted data in the project: the query action, so numbers come from every row.
    if ($Context.Databases -or @($paths | Where-Object { "$_" -match '^(?i)data/[^/]+\.json$' }).Count) { $ids.Add('actions:sql') }
    # Online information: how to use web sources, and the web action for the exact text of a page.
    if ($Text -match $script:WebLookupPattern -or @(Get-NamedSites $Text).Count) { $ids.Add('rules:websources'); $ids.Add('actions:web') }
    if (@(Get-M365Links $Text).Count) { $ids.Add('rules:m365links') }
    # Searching work files through the Retrieval API (setting copilotApi.retrieval, signed-in app registration).
    if ($Context -and $Context.Retrieval) { $ids.Add('actions:retrieve') }
    $ids.ToArray()
}

function Test-AgreeingReply {
    <# A short reply that is not a question, a refusal or a thank-you: after a proposal it agrees
       ("sounds good", "yes", "ok", "perfect", a thumbs-up). Eight words at most. #>
    param([string]$Text)
    $t = "$Text".Trim()
    if (-not $t -or $t.Contains('?')) { return $false }
    if (@($t -split '\s+').Count -gt 8) { return $false }
    if ($t -match '(?i)^\s*(how|why|what|where|which|who|when|hoe|waarom|wat|waar|welke|wie|wanneer)\b') { return $false }
    -not ($t -match '(?i)\b(no|nope|not now|later|wait|stop|cancel|never ?mind|thanks|thank you|thx|nee|niet nu|wacht|laat maar|bedankt|dank je|dank u|dankjewel)\b')
}

function Get-TaskIntent {
    <# Intent is independent of subject. Fixed cues; questions do not authorize changes. #>
    # -Proposal: the last answer-only turn ended with a change Copilot proposed or wrote (Agent
    # $State.PendingProposal), so a short agreeing reply ("sounds good", "yes", "ok") approves it.
    param([string]$Text, [string]$Mode = '', [string]$Previous = '', [switch]$Proposal)
    if ($Mode -eq 'plan' -or $Text -match '(?i)\b(do not|don.t|without|no|geen|niet)\s+(make\s+)?(changes?|edit\w*|modif\w*|chang\w*|wijzig\w*|aanpass\w*)\b|\b(review|plan|explain|analyse|analyze) only\b') { return 'investigate' }
    # A go-ahead ("go ahead as suggested", "yes please, do it", "doe maar") approves what Copilot proposed:
    # a change, also after an answer-only turn. A bare "continue" goes on with the same intent.
    if ($Text -match $script:GoAheadPattern) { return 'change' }
    if ($Proposal -and (Test-AgreeingReply $Text)) { return 'change' }
    if ($Text -match '(?i)^\s*(continue|ga door)[.!\s]*$' -and $Previous -in 'answer', 'investigate', 'change') { return $Previous }
    # "Nothing changed", "it is still blue", "try again": the last change did not take effect, so this
    # asks for a working change, also when worded as a question ("why is it still blue?").
    if (Test-NotAppliedReport $Text) { return 'change' }
    if ($Text -match '(?i)^\s*(how (do|can|should|would)|why|what (does|is|are|would)|where (is|are)|which|explain|hoe|waarom|wat doet)\b' -and $Text -notmatch '(?i)\b(and|then|en)\s+(please\s+)?(fix|implement|apply|change|update|edit|repareer)\b') { return 'answer' }
    if ($Text -match $script:ChangePattern -or $Text -match $script:FixPattern -or $Text -match '(?i)\b(write|save|export|schrijf|sla op)\b') { return 'change' }
    if ($Text -match '(?i)\b(review|investigate|inspect|diagnos\w*|analy[sz]e|audit|check|read|find|search|onderzoek|controleer|lees)\b') { return 'investigate' }
    'answer'
}

function Get-TaskKind {
    <# 'chat', 'assistant', 'project', 'coding' or 'mixed'. With the project's traits and file paths,
       a request in a project with code also counts as coding when it asks for a change, names a
       part of an app, reports a problem, asks how or why something works, or names a project file;
       a request naming a project file is at least project work. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text, [string[]]$Traits = @(), [string[]]$Paths = @())
    $coding = $Text -match $script:CodingPattern
    $m365 = $Text -match $script:M365Pattern
    $project = ($Text -match $script:ProjectPattern) -or (Test-NamesProjectFile $Text $Paths)
    if (-not $coding -and -not $m365 -and $Traits -contains 'code' -and $Text.Trim()) {
        $coding = ($Text -match $script:ChangePattern) -or ($Text -match $script:AppPartPattern) -or ($Text -match $script:ProblemPattern) -or ($Text -match $script:CodeQuestionPattern) -or (Test-NamesProjectFile $Text $Paths)
    }
    if ($coding -and $m365) { return 'mixed' }
    if ($coding) { return 'coding' }
    if ($m365) { return 'assistant' }   # also when the result goes into a file: the assistant can save one
    if ($project) { return 'project' }
    'chat'
}

function Get-PromptParts {
    <# Ordered part ids a kind of task needs. #>
    param([Parameter(Mandatory)][string]$Kind)
    switch ($Kind) {
        'assistant' { @('role:assistant', 'm365', 'save', 'location') }
        'project'   { @('role:project', 'actions', 'rules', 'project') }
        'coding'    { @('role:coding', 'actions', 'rules', 'project') }
        'mixed'     { @('role:coding', 'actions', 'rules', 'm365', 'project') }
        'fetch'     { @('fetch') }                                  # saved fetch prompt: the answer becomes a file
        'fetch-m365' { @('role:assistant', 'm365', 'fetch') }
        'runbook'   { @('role:assistant', 'm365', 'runbook') }   # data runbook: JSON export, read-only
        'runbook-web' { @('role:research', 'runbook-web') }      # a runbook with sources: web (no Microsoft 365)
        default     { @() }
    }
}

function Read-PromptPart([string]$AppRoot, [string]$Name) {
    $t = ([IO.File]::ReadAllText((Join-Path $AppRoot "prompts\$Name"))).Trim()
    # Data copies turned off (setting dataCopies): no word about the helper program keeping them.
    if ($Name -eq 'rules\web.md' -and -not (Test-DataCopiesOn $AppRoot)) { $t = $t -replace '; when the data is also a \.json file[^)]*', ';' }
    # React needs Node.js and npm to build; without them a React setup cannot work here.
    if ($Name -eq 'rules\react.md') { $t += "`n" + $(if (Test-ToolInstalled 'npm') { $script:ReactWithNpm } elseif (Test-WebBuildOn (Split-Path -Parent $PSScriptRoot)) { $script:ReactBuiltIn } else { $script:ReactWithoutNpm }) }
    $t
}

function Get-PromptPart {
    param([Parameter(Mandatory)][string]$AppRoot, [Parameter(Mandatory)][string]$Id, $Context)
    switch -Regex ($Id) {
        '^role:(.+)$' { return Read-PromptPart $AppRoot "roles\$($Matches[1]).md" }
        '^actions$'   { return Read-PromptPart $AppRoot 'actions.md' }
        '^rules$'     { return Read-PromptPart $AppRoot 'rules.md' }
        '^rules:environment$' { return Get-EnvironmentText }
        '^rules:web$' {
            $part = Read-PromptPart $AppRoot 'rules\web.md'
            # One-file project: the one-file rules replace the lines about splitting into files.
            if ("$($Context.Build)" -eq 'single') { $part = (@($part.Split("`n") | Where-Object { $_ -notlike '- Web apps: one part per file*' -and $_ -notlike '- Web folders*' -and $_ -notlike '- A page opened straight from disk*' }) -join "`n").Trim() }
            return $part
        }
        '^rules:runbook$' {
            # With the blank template, in a four-backtick fence (the template has ```json blocks).
            $tpl = Join-Path $AppRoot 'templates\runbooks\blank.runbook.md'
            $part = Read-PromptPart $AppRoot 'rules\runbook.md'
            $fence = '````'
            if (Test-Path -LiteralPath $tpl) { $part += "`n`nRUNBOOK TEMPLATE`n$fence`n" + ([IO.File]::ReadAllText($tpl).Replace("`r`n", "`n").Trim()) + "`n$fence" }
            return $part
        }
        '^rules:uikit$' {
            # Only the kit parts that are switched on (Settings > UI kit).
            $lines = @((Read-PromptPart $AppRoot 'rules\uikit.md').Split("`n"))
            if (-not (Test-UiKitPart 'interactive' $AppRoot)) {
                $lines = @($lines | Where-Object { $_ -notlike '- Interactive parts*' })
                $lines = @(foreach ($l in $lines) { if ($l -like '- Page header:*') { $l -replace ' A light/dark switch is .*$', '' } else { $l } })
            }
            if (-not (Test-UiKitPart 'charts' $AppRoot)) {
                # No kit charts: no dashboard example either, and a chart library gets the kit's colours.
                $lines = @($lines | Where-Object { $_ -notlike '- Charts:*' -and $_ -notlike '- Dashboards:*' -and $_ -notlike '- Your choice, the kit*' })
                $lines = @(foreach ($l in $lines) { if ($l -like '- Anything a page draws itself*') { $l -replace 'No chart library \(they bring their own colours\) and no colours of your own\.', 'A chart library gets these colours too, never its own palette.' -replace 'take KitCharts\.palette\(N\) \(the N preset colours in order; read them again on kit:theme\), or ', 'read them with ' } elseif ($l -like '- Chart colours:*') { $l -replace " The kit's charts do this by themselves;", '' } else { $l } })
            }
            if (-not (Test-UiKitPart 'icons' $AppRoot)) { $lines = @($lines | Where-Object { $_ -notlike '- Icons (Lucide*' }) }
            if (-not (Test-UiKitPart 'dashboard' $AppRoot)) { $lines = @($lines | Where-Object { $_ -notlike '- Dashboard parts*' }) }
            if (-not (Test-UiKitPart 'print' $AppRoot)) { $lines = @($lines | Where-Object { $_ -notlike '- Printing:*' }) }
            if (-not (Test-UiKitPart 'extras' $AppRoot)) { $lines = @($lines | Where-Object { $_ -notlike '- More components*' }) }
            if (-not (Test-UiKitPart 'sql' $AppRoot)) { $lines = @($lines | Where-Object { $_ -notlike '- SQL in the page*' }) }
            if (-not (Test-UiKitPart 'python' $AppRoot)) { $lines = @($lines | Where-Object { $_ -notlike '- Python in the page*' }) }
            if (-not (Test-UiKitPart 'data' $AppRoot)) { $lines = @($lines | Where-Object { $_ -notlike '- Reading files*' -and $_ -notlike '- Export:*' }) }
            elseif (-not (Test-UiKitPart 'pdf' $AppRoot)) { $lines = @(foreach ($l in $lines) { if ($l -like '- Reading files*') { $l -replace ' PDF: .*', ' PDF files cannot be read in the page (pdf.js is switched off).' } else { $l } }) }
            $text = $lines -join "`n"
            # Tailwind (setting uiKitParts.tailwind): in a project that uses it, the kit's names for Tailwind.
            if ($Context.Tailwind -and (Test-UiKitPart 'tailwind' $AppRoot)) { $lines += '- Tailwind: this project uses Tailwind CSS. Components come from the kit''s classes (kit-btn, kit-table, kit-panel, kit-chart ...), never rebuilt from utilities; Tailwind utilities are for layout and spacing, with the kit''s names only: bg-kit-accent, bg-kit-surface, text-kit-text, text-kit-muted, border-kit-border, bg-kit-chart-1 to bg-kit-chart-6, rounded-kit, rounded-kit-lg, shadow-kit, font-kit, p-kit-1 to p-kit-7 (also m-, gap-, space-), text-kit-xs to text-kit-xl. They come from styles/kit/tailwind/ (the helper program writes it): kit-tailwind.css for Tailwind 4, imported right after tailwindcss in the main stylesheet; kit-preset.cjs for Tailwind 3, in presets in tailwind.config. The page also loads styles/kit/tokens.css and styles/kit/kit.css. Never Tailwind''s own colours (bg-blue-500, text-gray-600), made-up values (bg-[#123456], text-[13px], rounded-[10px]), gradient text (bg-clip-text with a gradient) or backdrop-blur.' }
            # Dark mode (setting uiKitDarkMode): light only unless asked, following the computer, or with a switch.
            $dark = Get-UiKitDarkMode $AppRoot
            if ($dark -ne 'switch') { $lines = @(foreach ($l in $lines) { if ($l -like '- Page header:*') { $l -replace ' A light/dark switch is .*$', '' } else { $l } }) }
            if ($dark -eq 'light-only') { $lines += '- Light only: pages are light, with no dark mode and no light/dark switch, unless the person asks for one; then copy the dark values from .streamhub/ui-kit/tokens.css into styles/kit/tokens.css and add a light/dark switch' + $(if (Test-UiKitPart 'interactive' $AppRoot) { ' (<button class="kit-btn kit-btn--ghost kit-btn--icon" type="button" data-kit-theme aria-label="Switch the theme"><span data-kit-icon="moon" aria-hidden="true"></span></button>, kit.js)' }) + '.' }
            elseif ($dark -eq 'follow-system') { $lines += '- Dark mode follows the computer by itself (tokens.css); no light/dark switch unless the person asks for one.' }
            $text = $lines -join "`n"
            # The catalogue is the shared one beside the projects when the project has it (shared/ui-kit).
            if ("$($Context.Root)") { $catRel = Get-UiKitCatalog "$($Context.Root)"; if ($catRel -ne '.streamhub/ui-kit') { $text = $text.Replace('.streamhub/ui-kit', $catRel) } }
            $colors = Get-UiKitColors $AppRoot
            if ($colors -ne 'blue') { $text = $text -replace ' With the blue palette the named colours are[^.]*\.[^.]*\.', '' }
            if ($colors -eq 'none') {
                # Colours: None. No palette is set: Copilot uses the colours the project or the request asks for.
                $text = @(foreach ($l in $text.Split("`n")) {
                    if ($l -like '- Anything a page draws itself*' -or $l -like '- Chart colours:*') { continue }
                    if ($l -like '- Colours:*') { '- Colours: no colours are set for this project. The tokens in styles/kit/tokens.css are neutral starting values only: use the colours the project already has or the request asks for, set them in tokens.css (--kit-accent, --kit-chart-1...) or in your own CSS. Hard-coded colours and gradients are fine.' }
                    elseif ($l -like '- Restyle through the tokens*') { $l -replace 'do not hard-code colours, sizes or shadows', 'do not hard-code sizes or shadows' -replace 'Your own CSS uses the same tokens\. ', '' }
                    else { $l }
                }) -join "`n"
            }
            # One-file project: the kit comes in through the page's own blocks, not through styles/kit/ files.
            if ("$($Context.Build)" -eq 'single') { $text += "`n- One-file page: the kit reaches the page through its data-streamhub=`"kit`" blocks (see the one-file rules), never through link or script tags to styles/kit/. Use the kit's classes, scripts, charts and icons the same way; the helper program puts what the page uses in the blocks. Change colours and sizes in styles/kit/tokens.css." }
            if ("$($Context.Build)" -eq 'single') {
                # The kit's files are not linked from a one-file page: every line that says so is reworded.
                $text = $text.Replace(' Link tokens.css, then kit.css, before your own styles.', ' The kit block the helper program fills (data-streamhub="kit") brings tokens.css and kit.css into the page.')
                $text = $text -replace ' \(styles/kit/kit\.js after the markup\)', '' -replace 'need styles/kit/kit\.js after the markup; ', '' -replace '\(styles/kit/kit\.js after the markup; see', '(see'
                $text = $text.Replace('loaded by styles/kit/kit-icons.js (include it after the markup)', 'drawn by the kit block').Replace('styles/kit/kit-charts.js draws them', 'the kit block draws them')
                $text = $text.Replace('load <script src="styles/kit/vendor/sqljs/sql-asm.js"></script> and <script src="styles/kit/kit-sql.js"></script> (in that order), then', 'the kit block brings the engine when the page calls KitSql; then')
                $text = $text -replace '- Python in the page: <script src="styles/kit/kit-python\.js"></script>, then', '- Python in the page: not in a one-file page (it is opened from disk, and Python needs a served page); only on a served page,'
                $text = $text.Replace('uses styles/kit/kit-data.js:', 'uses KitData (the kit block brings it):').Replace('styles/kit/kit-data.js (include it before your script). KitData.readFile', 'KitData (the kit block brings it). KitData.readFile')
            }
            if ($dark -eq 'light-only') {
                # No dark values in this project's tokens: nothing is asked for dark.
                $text = $text.Replace('they already pick readable colours for light and dark', 'they already pick readable colours').Replace('Keep text readable in light and dark (WCAG AA', 'Keep text readable (WCAG AA').Replace('; read them again on kit:theme', '')
            }
            if (-not (Test-UiKitPart 'react' $AppRoot)) { $text = $text -replace ' In a React project use styles/kit/react/ instead:[^\n]*', '' -replace '; React: Chart from styles/kit/react/', '' -replace ' React: Icon from styles/kit/react/\.', '' -replace ' React: useFileData from styles/kit/react/\.', '' -replace ' and React parts come the same way', ' come the same way' -replace ', or an import from styles/kit/react/', '' }
            return $text
        }
        '^rules:psgui$' {
            $g = Read-PromptPart $AppRoot 'rules\psgui.md'
            # Without the UI kit: the Windows look (the helpers stay).
            if (-not (Test-UiKitOn $AppRoot)) {
                $g = (@($g.Split("`n") | Where-Object { $_ -notlike '- The look comes from the UI kit*' }) -join "`n")
            }
            # Scripts limited by the computer's policy: a WPF app cannot run in this project folder.
            $lm = if ($Context -and $Context.Root) { Get-ScriptLanguageMode $Context.Root } else { '' }
            if ($lm -eq 'ConstrainedLanguage') {
                $g = $g.TrimEnd() + "`n- This computer runs scripts from this project folder in PowerShell's Constrained Language Mode (a company policy): Add-Type and XamlReader are blocked, so a WPF or Windows Forms window app cannot run here. Tell the person so before building one, and offer a web page with the UI kit instead (it opens in Edge from the same folder)."
            }
            return $g
        }
        '^rules:design$' {
            # Light only (setting uiKitDarkMode): no dark mode unless the person asks for one.
            $d = Read-PromptPart $AppRoot 'rules\design.md'
            if ((Test-UiKitOn $AppRoot) -and (Get-UiKitDarkMode $AppRoot) -eq 'light-only') { $d = $d -replace '- Light and dark both work\.', '- Pages are light only unless the person asks for a dark mode (then light and dark both work).' }
            return $d
        }
        '^rules:(.+)$' { return Read-PromptPart $AppRoot "rules\$($Matches[1]).md" }
        '^actions:run$' { return Read-PromptPart $AppRoot 'actions-run.md' }
        '^actions:project$' { return Read-PromptPart $AppRoot 'actions-project.md' }
        '^actions:web$' { return Read-PromptPart $AppRoot 'actions-web.md' }
        '^actions:sql$' { return Read-PromptPart $AppRoot 'actions-sql.md' }
        '^actions:retrieve$' { return Read-PromptPart $AppRoot 'actions-retrieve.md' }
        '^m365$'      { return Read-PromptPart $AppRoot 'm365.md' }
        '^save$'      { return Read-PromptPart $AppRoot 'save.md' }
        '^fetch$'     { return Read-PromptPart $AppRoot 'fetch.md' }
        '^retry$'     { return Read-PromptPart $AppRoot 'retry.md' }
        '^review$'    { return Read-PromptPart $AppRoot 'review.md' }
        '^review-(code|cross)$' { return Read-PromptPart $AppRoot "review-$($Matches[1]).md" }
        '^runbook$'   { return Read-PromptPart $AppRoot 'runbook.md' }
        '^runbook-web$' { return Read-PromptPart $AppRoot 'runbook-web.md' }
        '^clarify$'   { return Read-PromptPart $AppRoot 'clarify.md' }
        '^plan-first$' { return Read-PromptPart $AppRoot 'plan-first.md' }
        '^location$'  { return [string]$Context.Location }
        '^project$'   { return [string]$Context.Full }
    }
    throw "Unknown prompt part '$Id'"
}

function New-PromptMessage {
    <#
    .SYNOPSIS The text to send for one request: the parts this kind of task needs that the chat has
              not had yet, then the request. A plain chat message is sent as it is.
    .PARAMETER Sent  HashSet of part ids already sent in this chat; updated with the parts added here.
    .PARAMETER Context  @{ Location = '...'; Full = '...' } describing the project folder.
    #>
    param(
        [Parameter(Mandatory)][string]$AppRoot,
        [Parameter(Mandatory)][string]$Kind,
        [AllowEmptyString()][string]$Text = '',
        [Parameter(Mandatory)]$Sent,
        $Context = @{ Location = ''; Full = '' },
        [string]$Summary
    )
    # Base parts, with the case-specific modules after the part they belong to (the run action
    # after the actions, rule modules after the rules). A follow-up that needs a module the chat
    # has not had yet gets just that module.
    $ids = New-Object System.Collections.Generic.List[string]
    $modules = if ($Kind -in 'project', 'coding', 'mixed') { @(Get-PromptModules $Text $Context) } else { @() }
    foreach ($id in Get-PromptParts $Kind) {
        $ids.Add($id)
        if ($id -eq 'actions') { foreach ($m in $modules) { if ($m -like 'actions:*') { $ids.Add($m) } } }
        if ($id -eq 'rules') { foreach ($m in $modules) { if ($m -like 'rules:*') { $ids.Add($m) } } }
    }
    $out = New-Object System.Collections.Generic.List[string]
    $baseAdded = $false
    foreach ($id in $ids) {
        if ($Sent.Contains($id)) { continue }
        $part = Get-PromptPart $AppRoot $id $Context
        if ($part) { $out.Add($part); if ($id -notmatch ':' -or $id -like 'role:*') { $baseAdded = $true } }
        [void]$Sent.Add($id)
    }
    if ($Summary) { $out.Add("Summary of the previous chat:`n$Summary"); $baseAdded = $true }
    if ($out.Count -and -not $baseAdded -and $Text) {
        # Only new modules: the follow-up as usual, with those rules and the reminder.
        return "$($out -join "`n`n")`n`nRequest: $Text`n`n$(Read-PromptPart $AppRoot 'reminder.md')"
    }
    if (-not $out.Count) {
        # A follow-up in a chat that already has the instructions: a one-line reminder for work on
        # files, because Copilot tends to explain instead of act once the instructions are far back.
        if ($Text -and $Kind -in 'coding', 'project', 'mixed') { return "$Text`n`n$(Read-PromptPart $AppRoot 'reminder.md')" }
        return $Text
    }
    $body = $out -join "`n`n"
    if ($Text) { $body += "`n`nRequest: $Text" }
    $body
}

# --- Agent: auto (the agent picker next to Response) ---------------------------------------
# StreamHub picks one of Copilot's agents by fixed words, never by understanding the request.
# Kept narrow on purpose: an agent run takes minutes and may count against a monthly limit, so a
# request goes to an agent only when it clearly asks for what the agent is for.
$script:AutoCodeWork = '(?i)\b(code|script|function|component|button|page|app|website|dashboard|bug|error|compile|build|refactor|deploy|install|repo(sitory)?)\b|\.(ps1|psm1|py|js|ts|tsx|jsx|html?|css|cs|java|sql|cmd|bat)\b'
$script:AutoResearch = '(?i)\b(research|investigate|deep[ -]?dive|look into|find out (what|how|why|whether|which)|state of the art|market (analysis|research|overview|size|trends?)|competitors?|competitive (landscape|analysis)|industry trends?|best practices (for|in|on)|literature|with (sources|citations|references)|cite (your )?sources|onderzoek|zoek uit|marktanalyse|concurrent(en|ie))\b'
$script:AutoAnalysis = '(?i)\b(analy[sz]e|analysis|analyses|chart|charts|graph|plot|visuali[sz]e|trend|trends|statistics?|correlat\w*|forecast|regression|distribution|outliers?|pivot|average|median|breakdown|analyseer|grafiek|statistiek)\b'
$script:AutoDataFile = '(?i)[^\s''"()@/]+\.(csv|tsv|xlsx|xlsm|xls|json|parquet)\b'

function Get-AutoAgent {
    <# Which agent answers a message when the picker says Auto: @{ agent = researcher | analyst | '';
       why }. Analyst: analysis words and a data file attached or named (csv, xlsx, json...).
       Researcher: words that ask for research (research, investigate, competitors, market, with
       sources...) in a request of five words or more. Not for work on code or app parts (that stays
       with Copilot and the helper program's actions); plain chat otherwise. #>
    param([AllowEmptyString()][string]$Text)
    if (-not $Text -or -not $Text.Trim()) { return @{ agent = ''; why = '' } }
    if ($Text -match $script:AutoCodeWork -or $Text -match $script:FixPattern) { return @{ agent = ''; why = 'work on code or an app stays with Copilot' } }
    $data = [regex]::Match($Text, $script:AutoDataFile)
    $ana = [regex]::Match($Text, $script:AutoAnalysis)
    if ($data.Success -and $ana.Success) { return @{ agent = 'analyst'; why = "analysis ('$($ana.Value)') of a data file ($($data.Value))" } }
    $res = [regex]::Match($Text, $script:AutoResearch)
    if ($res.Success -and @($Text.Trim() -split '\s+').Count -ge 5) { return @{ agent = 'researcher'; why = "a request for research ('$($res.Value)')" } }
    @{ agent = ''; why = '' }
}

Export-ModuleMember -Function Test-AgreeingReply, Test-NotAppliedReport, Get-NotAppliedBrief, Get-NotAppliedRefusal, Test-ChangeAsk, Get-UserFirstMessage, Get-TaskIntent, Test-LeakReport, Test-LookRequest, Test-ToolInstalled, Get-AutoAgent, Get-EnvironmentText, Test-NamesProjectFile, Get-TaskKind, Get-PromptParts, Get-PromptPart, Get-PromptModules, Get-ProjectTraits, New-PromptMessage, Test-BuildRequest, Test-LookUnclear
