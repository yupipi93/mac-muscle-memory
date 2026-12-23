require("hs.ipc")

-- Ajustes rapidos. De la rueda del raton solo se toca el scroll encima del Dock, que cambia de
-- escritorio (DOCK_SCROLL_ENABLED; si cambia al reves, SCROLL_INVERT = true). El clic central
-- es el de cada app desde 2026-11-12, peticion del usuario: no lo remapees.
local DOCK_SCROLL_ENABLED = true
local SCROLL_INVERT = false
local SCROLL_COOLDOWN = 0.28
local DOCK_FALLBACK_STRIP = 6
-- La raiz del repo se deduce de donde apunta el enlace ~/.hammerspoon/init.lua, asi que el
-- repositorio puede vivir en cualquier carpeta y con cualquier nombre.
local REPO = (hs.fs.pathToAbsolute(hs.configdir .. "/init.lua") or ""):match("^(.*)/hammerspoon/init%.lua$")
    or (os.getenv("HOME") .. "/code/projects/mac-muscle-memory")
local SPACESWITCH = REPO .. "/helper/spaceswitch"
local SPACESWITCH_GAP = "20"
local NOSWOOSH = os.getenv("HOME") .. "/Applications/noswoosh.app/Contents/MacOS/noswoosh"

-- El cambio de escritorio es instantaneo, asi que no queda ninguna pista visual de hacia
-- que lado te has movido. Estas constantes dibujan un barrido en la direccion del cambio.
-- HINT_ENABLED = false lo desactiva; HINT_DURATION es el unico numero que querras tocar.
local HINT_ENABLED = true
local HINT_DURATION = 0.114
local HINT_ALPHA = 0.42
local HINT_FPS = 120

-- Un barrido por pantalla, creado una sola vez y reutilizado: construirlos en cada cambio
-- costaria mas que la propia animacion.
local hintCanvases = nil
local hintTimer = nil

local function buildHintCanvases()
    local canvases = {}
    for _, screen in ipairs(hs.screen.allScreens()) do
        local f = screen:fullFrame()
        local c = hs.canvas.new(f)
        -- Un degradado, no un panel solido: con un borde duro el barrido entra y sale de
        -- golpe y se percibe como un parpadeo en vez de como movimiento.
        c:appendElements({
            type = "rectangle",
            action = "fill",
            fillGradient = "linear",
            fillGradientAngle = 0,
            fillGradientColors = {
                { white = 0, alpha = 1 },
                { white = 0, alpha = 0 },
            },
            frame = { x = 0, y = 0, w = f.w, h = f.h },
        })
        -- Sin esto el barrido se queda en el escritorio de origen y no se ve al llegar.
        c:behaviorAsLabels({ "canJoinAllSpaces", "stationary" })
        c:level(hs.canvas.windowLevels.overlay)
        c:clickActivating(false)
        c:alpha(0)
        canvases[#canvases + 1] = { canvas = c, width = f.w, height = f.h }
    end
    return canvases
end

local function showSwitchHint(direction)
    if not HINT_ENABLED then return end
    if not hintCanvases then hintCanvases = buildHintCanvases() end
    if hintTimer then hintTimer:stop() end

    -- El contenido se mueve al contrario que el escritorio: ir al siguiente (derecha)
    -- desplaza lo que ves hacia la izquierda.
    local sign = (direction < 0) and 1 or -1

    for _, h in ipairs(hintCanvases) do
        h.canvas:alpha(0)
        h.canvas[1].frame = { x = -sign * h.width, y = 0, w = h.width, h = h.height }
        h.canvas[1].fillGradientAngle = (sign > 0) and 0 or 180
        h.canvas:show()
    end

    local started = hs.timer.secondsSinceEpoch()
    hintTimer = hs.timer.doEvery(1 / HINT_FPS, function()
        local progress = (hs.timer.secondsSinceEpoch() - started) / HINT_DURATION
        if progress >= 1 then
            hintTimer:stop()
            hintTimer = nil
            for _, h in ipairs(hintCanvases) do
                h.canvas:alpha(0)
                h.canvas:hide()
            end
            return
        end

        -- Desacelera al final, que es lo que hace que se lea como un movimiento y no como
        -- un salto. Y la opacidad sube y baja en seno, de modo que empieza y acaba en cero:
        -- sin cortes bruscos no hay parpadeo.
        local eased = 1 - (1 - progress) ^ 3
        local alpha = math.sin(math.pi * progress) * HINT_ALPHA

        for _, h in ipairs(hintCanvases) do
            h.canvas:alpha(alpha)
            h.canvas[1].frame = {
                x = sign * (eased - 1) * h.width,
                y = 0,
                w = h.width,
                h = h.height,
            }
        end
    end)
end

-- Las pantallas cambian de resolucion o se conectan y desconectan; los lienzos cacheados
-- dejarian de cubrirlas.
hintScreenWatcher = hs.screen.watcher.new(function()
    if hintTimer then hintTimer:stop(); hintTimer = nil end
    if hintCanvases then
        for _, h in ipairs(hintCanvases) do h.canvas:delete() end
        hintCanvases = nil
    end
end)
hintScreenWatcher:start()

-- Un hs.task sin referencia viva puede ser recolectado antes de ejecutarse, y entonces el
-- cambio de escritorio falla de forma intermitente. Mantenemos la referencia hasta que
-- termina.
local pendingTasks = {}
local function runTask(path, args, done)
    local task
    task = hs.task.new(path, function(...)
        pendingTasks[task] = nil
        if done then done(...) end
    end, args)
    pendingTasks[task] = true
    task:start()
end

-- hs.eventtap no sirve para este atajo: pone la bandera de Control en la flecha pero nunca
-- pulsa Control de verdad, y el sistema no lo reconoce. Hay que emitir un key down real de
-- Control y luego la flecha limpia. Eso hace el binario spaceswitch, en unos 127 ms frente a
-- los 450 ms de cliclick, que es lo que se notaba como retardo antes de la animacion.
-- hs.spaces.gotoSpace tampoco sirve: falla con "no display with specified id found" porque
-- el Dock registra el monitor como "Main" en vez de su UUID.
-- noswoosh cambia de escritorio en unos 130 ms contra los 1165 ms de la animacion nativa,
-- que macOS 27 ya no deja configurar por ningun ajuste. Mantiene los escritorios nativos
-- compartidos entre las tres pantallas. spaceswitch queda como respaldo si no esta instalado.
local useNoswoosh = hs.fs.attributes(NOSWOOSH) ~= nil

local function pressSpaceShortcut(direction)
    local key = (direction < 0) and "left" or "right"
    showSwitchHint(direction)
    if useNoswoosh then
        runTask(NOSWOOSH, { key })
    else
        runTask(SPACESWITCH, { key, SPACESWITCH_GAP })
    end
end

local function spaceNeighbour(screen, direction)
    local spaces = hs.spaces.spacesForScreen(screen)
    if not spaces then return nil end

    local current = hs.spaces.activeSpaceOnScreen(screen)
    local index = nil
    for i, id in ipairs(spaces) do
        if id == current then
            index = i
            break
        end
    end
    if not index then return nil end

    local target = index + direction
    if target < 1 or target > #spaces then return nil end
    return spaces[target]
end

-- Mover la ventana enfocada al escritorio de al lado, y seguirla.
-- Ctrl+Cmd+Shift+Left / Ctrl+Cmd+Shift+Right. Era Ctrl+Shift+flecha hasta 2026-09-24; se movio
-- junto con el cambio de escritorio (Ctrl+Cmd+flecha) para que los dos vayan a juego.

-- hs.spaces.moveWindowToSpace devuelve exito pero no mueve nada en macOS 27, asi que
-- replicamos el gesto manual: agarrar la ventana por la barra de titulo y cambiar de
-- escritorio mientras sigue agarrada, que es como lo hace macOS de forma nativa.
local SPACE_MOVE_HOLD = 0.06        -- segundos que se sigue sujetando tras cambiar la vista
local SPACE_MOVE_TIMEOUT = 3        -- si la vista no cambia en este tiempo, se suelta igual
local spaceMoveBusy = false

-- Donde agarrar la barra de titulo. El 85% del ancho funciona en Cursor y Chrome, pero en las
-- apps con barra unificada (titulo y herramientas en la misma franja) ese punto cae encima de
-- un control: el buscador en Notas, el boton Compartir en Finder. El clic lo activa y la
-- ventana no se agarra. Asi que se lee la barra por Accessibility y, si el 85% esta ocupado,
-- se agarra en el centro del hueco libre mas cercano. Si Accessibility no dice nada (o no hay
-- hueco) se usa el 85% de siempre, asi que las apps que ya funcionaban no cambian.
local GRAB_PREFERRED = 0.85         -- fraccion del ancho donde se intenta agarrar primero
local GRAB_DY = 10                  -- pixeles por debajo del borde superior
local GRAB_MARGIN = 8               -- distancia minima a cualquier control
local GRAB_LEFT_RESERVED = 80       -- los tres semaforos de la izquierda
local GRAB_AX_DEPTH = 6
local GRAB_AX_BUDGET = 0.15         -- segundos maximos leyendo Accessibility

-- Contenedores y texto: se pueden pisar sin activar nada, y se recorren por dentro.
local GRAB_PASSTHROUGH_ROLES = {
    AXWindow = true, AXToolbar = true, AXGroup = true, AXSplitGroup = true,
    AXStaticText = true, AXImage = true, AXUnknown = true, AXLayoutArea = true,
}
-- Contenido de la ventana: nunca forma parte de la barra y recorrerlo es caro (una web
-- entera en Chrome, miles de filas en Finder). Cualquier otro rol cuenta como control.
local GRAB_SKIP_ROLES = {
    AXScrollArea = true, AXWebArea = true, AXTable = true, AXOutline = true,
    AXBrowser = true, AXList = true, AXSplitter = true,
}

-- Intervalos [x1, x2] ocupados por controles que cortan la fila y; nil si no se pudo leer.
local function titleBarControls(win, y)
    local ok, root = pcall(hs.axuielement.windowElement, win)
    if not ok or not root then return nil end
    local deadline = hs.timer.secondsSinceEpoch() + GRAB_AX_BUDGET
    local blocked = {}

    local function walk(el, depth)
        if depth > GRAB_AX_DEPTH or hs.timer.secondsSinceEpoch() > deadline then return end
        for _, child in ipairs(el:attributeValue("AXChildren") or {}) do
            local role = child:attributeValue("AXRole") or "AXUnknown"
            local p, s = child:attributeValue("AXPosition"), child:attributeValue("AXSize")
            if p and s and s.w > 0 and s.h > 0 and y >= p.y and y < p.y + s.h
                and not GRAB_SKIP_ROLES[role] then
                if GRAB_PASSTHROUGH_ROLES[role] then
                    walk(child, depth + 1)
                else
                    table.insert(blocked, { p.x, p.x + s.w })
                end
            end
        end
    end

    local walked = pcall(walk, root, 1)
    if not walked then return nil end
    return blocked
end

local function grabPoint(win)
    local frame = win:frame()
    local y = math.floor(frame.y + GRAB_DY)
    local preferred = math.floor(frame.x + frame.w * GRAB_PREFERRED)
    local fallback = { x = preferred, y = y, how = "85%" }

    local blocked = titleBarControls(win, y)
    if not blocked or #blocked == 0 then return fallback end

    local function isFree(x)
        for _, b in ipairs(blocked) do
            if x > b[1] - GRAB_MARGIN and x < b[2] + GRAB_MARGIN then return false end
        end
        return true
    end
    if isFree(preferred) then return fallback end

    table.sort(blocked, function(a, b) return a[1] < b[1] end)
    local lo, hi = frame.x + GRAB_LEFT_RESERVED, frame.x + frame.w - GRAB_MARGIN
    local best, bestDistance = nil, math.huge
    local cursor = lo
    local function consider(x1, x2)
        if x2 - x1 < 2 * GRAB_MARGIN + 4 then return end
        local centre = math.floor((x1 + x2) / 2)
        local distance = math.abs(centre - preferred)
        if distance < bestDistance then best, bestDistance = centre, distance end
    end
    for _, b in ipairs(blocked) do
        consider(cursor, math.min(b[1], hi))
        cursor = math.max(cursor, b[2])
    end
    consider(cursor, hi)

    if not best then return fallback end
    return { x = best, y = y, how = "hueco" }
end

local function moveFocusedWindowToSpace(direction)
    if spaceMoveBusy then return end
    local win = hs.window.focusedWindow()
    if not win then return end

    -- Una ventana en pantalla completa real ya ocupa su propio escritorio, asi que no
    -- hay nada que mover y ademas no tiene barra de titulo que agarrar.
    if win:isFullScreen() then
        hs.alert.show("En pantalla completa no se puede mover: ya es su propio escritorio")
        return
    end

    local screen = win:screen()
    if not spaceNeighbour(screen, direction) then return end
    if not hs.fs.attributes(SPACESWITCH) then
        hs.alert.show("Falta helper/spaceswitch: ejecuta bin/apply.sh del repo")
        return
    end
    spaceMoveBusy = true

    -- El centro de la barra de titulo suele estar ocupado (el buscador en Cursor, una
    -- pestana en Chrome) y ahi el clic abre un desplegable en vez de arrastrar, cosa que
    -- solo se nota con la ventana maximizada. grabPoint busca un hueco libre de verdad.
    local chosen = grabPoint(win)
    local pt = { x = chosen.x, y = chosen.y }
    local grab = { x = pt.x + 3, y = pt.y }
    local origin = hs.mouse.absolutePosition()
    local before = hs.spaces.activeSpaceOnScreen(screen)
    local T = hs.eventtap.event.types

    -- Antes esto lo hacia cliclick con esperas fijas y tardaba ~700 ms en mover la ventana y
    -- ~980 ms en llegar la vista, mas lo que tardaras en soltar las teclas. Ahora (2026-09-24):
    --   1. Clic en la barra de titulo y tres eventos de arrastre de 1 px. Sin esos eventos
    --      macOS no considera la ventana agarrada y cambia de escritorio sin ella: medido.
    --   2. Atajo nativo Ctrl+Cmd+flecha con spaceswitch, sin esperar. noswoosh NO sirve aqui:
    --      no cambia de escritorio mientras hay un arrastre en curso (probado dos veces).
    --   3. Se suelta en cuanto la vista ha cambiado, en vez de tras un tiempo fijo.
    -- Resultado medido: ~356 ms hasta la vista, 6 de 6 movimientos correctos.
    --
    -- Ya NO se espera a que sueltes Ctrl+Cmd+Shift: spaceswitch pone las banderas explicitas
    -- en cada evento y las teclas que sigues pulsando no lo contaminan. Probado manteniendo
    -- Ctrl+Cmd+Shift pulsados durante el movimiento.
    hs.mouse.absolutePosition(pt)
    hs.eventtap.event.newMouseEvent(T.leftMouseDown, pt):post()
    for i = 1, 3 do
        hs.eventtap.event.newMouseEvent(T.leftMouseDragged, { x = pt.x + i, y = pt.y }):post()
    end

    showSwitchHint(direction)
    runTask(SPACESWITCH, { (direction < 0) and "left" or "right", "5" })

    local started = hs.timer.secondsSinceEpoch()
    local poll
    poll = hs.timer.doEvery(0.005, function()
        local changed = hs.spaces.activeSpaceOnScreen(screen) ~= before
        if not changed and hs.timer.secondsSinceEpoch() - started < SPACE_MOVE_TIMEOUT then return end
        poll:stop()
        hs.timer.doAfter(SPACE_MOVE_HOLD, function()
            hs.eventtap.event.newMouseEvent(T.leftMouseUp, grab):post()
            hs.mouse.absolutePosition(origin)
            spaceMoveBusy = false
        end)
    end)
end

hs.hotkey.bind({"ctrl", "cmd", "shift"}, "left", function() moveFocusedWindowToSpace(-1) end)
hs.hotkey.bind({"ctrl", "cmd", "shift"}, "right", function() moveFocusedWindowToSpace(1) end)

-- Mover la ventana enfocada al monitor de al lado.
-- Option+Shift+Left / Option+Shift+Right ("alt" en Hammerspoon es la tecla Option; en un teclado
-- Windows en modo Mac es la tecla Windows, no la Alt).
--
-- Esto no tiene nada que ver con los escritorios: cambiar de monitor es mover un marco por
-- la geometria de las pantallas, asi que no depende de ninguna de las APIs rotas.

local function moveWindowToScreen(direction)
    local win = hs.window.focusedWindow()
    if not win then return end

    if win:isFullScreen() then
        hs.alert.show("En pantalla completa no se puede cambiar de monitor")
        return
    end

    local current = win:screen()
    local target = (direction < 0) and current:toWest() or current:toEast()
    if not target then return end

    -- Reescala proporcionalmente, que es lo que se quiere entre pantallas de distinta
    -- resolucion, y con duracion cero para que no haya animacion de por medio.
    win:moveToScreen(target, false, true, 0)
end

-- Atajo: Option+Shift+Izquierda / Derecha (Win+Shift en un teclado Windows), como Super+Shift en
-- Ubuntu. Lo gestiona tileTap mas abajo. Era Ctrl+Option+flecha hasta el 2026-09-24.

-- Colocar la ventana como en Ubuntu con la tecla Windows, que en macOS es Option (2026-09-24):
--   Option+Izquierda / Derecha  -> mitad izquierda / derecha de su pantalla
--   Option+Arriba               -> maximizada (sin pantalla completa)
--   Option+Abajo                -> vuelve al tamano y sitio que tenia antes de colocarla
-- Se guarda el marco original la primera vez que se coloca una ventana, como hace GNOME, para
-- poder deshacer con Option+Abajo aunque se haya pasado por varias posiciones.
-- Precio: Option+flecha deja de mover el cursor por palabras o parrafos de forma nativa. Para
-- palabras ya esta Ctrl+flecha, que envia Option+flecha directamente a la app y no pasa por aqui.
local tileRestore = {}

local function tileWindow(where)
    local win = hs.window.focusedWindow()
    if not win or win:isFullScreen() then return end
    local id = win:id()
    if where == "restore" then
        local original = tileRestore[id]
        if original then
            win:setFrame(original, 0)
            tileRestore[id] = nil
        end
        return
    end
    if not tileRestore[id] then tileRestore[id] = win:frame() end
    local s = win:screen():frame()
    local frames = {
        left  = { x = s.x, y = s.y, w = s.w / 2, h = s.h },
        right = { x = s.x + s.w / 2, y = s.y, w = s.w / 2, h = s.h },
        max   = { x = s.x, y = s.y, w = s.w, h = s.h },
    }
    win:setFrame(frames[where], 0)
end

-- No se usa hs.hotkey: un atajo global de Option+flecha se tragaba tambien el Option+flecha que
-- Ctrl+flecha envia a la app para saltar palabras, y ese dejaba de funcionar (medido). Un event
-- tap puede mirar QUIEN envia la pulsacion: si la genera el propio Hammerspoon es esa conversion
-- y se deja pasar; si viene del teclado, se coloca la ventana.
local TILE_KEYS = {
    [hs.keycodes.map.left] = "left", [hs.keycodes.map.right] = "right",
    [hs.keycodes.map.up] = "max", [hs.keycodes.map.down] = "restore",
}
local OWN_PID = hs.processInfo.processID

-- Con Karabiner-Elements corriendo (2026-12-11) esta tap se aparta: Karabiner convierte Ctrl+flecha
-- en Option+flecha desde su teclado virtual, y aqui no se distingue de la tecla Windows (Option)
-- de verdad; las ventanas se movian al saltar palabras. Karabiner se queda la tecla Windows+flecha
-- y llama a windowKeys por `hs -c`, lo que ademas funciona con la entrada segura puesta.
karabinerRunning = false
local function refreshKarabinerRunning()
    local out = hs.execute("/usr/bin/pgrep -x Karabiner-Core-Service") or ""
    karabinerRunning = out:match("%d") ~= nil
end
refreshKarabinerRunning()
karabinerTimer = hs.timer.doEvery(15, refreshKarabinerRunning)

windowKeys = { tile = tileWindow, screen = moveWindowToScreen }

tileTap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(event)
    if karabinerRunning then return false end
    local where = TILE_KEYS[event:getKeyCode()]
    if not where then return false end
    local f = event:getFlags()
    if not f.alt or f.cmd or f.ctrl then return false end
    if event:getProperty(hs.eventtap.event.properties.eventSourceUnixProcessID) == OWN_PID then return false end
    if f.shift then
        -- Option+Shift+Izquierda / Derecha: la ventana al monitor de ese lado.
        if where == "left" then moveWindowToScreen(-1); return true end
        if where == "right" then moveWindowToScreen(1); return true end
        return false
    end
    tileWindow(where)
    return true
end)
tileTap:start()

-- Bloquear la sesion con Ctrl+Cmd+L, al estilo del Win+L / Ctrl+Alt+L de Windows y Ubuntu.
-- Primero fue Ctrl+Alt+L; se probo, funcionaba, y se prefirio Ctrl+Cmd+L (2026-09-24).
-- Ningun atajo de sistema usa esa combinacion. El nativo de macOS es Ctrl+Cmd+Q y sigue ahi.
-- Bloquea de verdad, no cierra la sesion: usa SACLockScreenImmediate, la misma llamada que
-- Ctrl+Cmd+Q, y la contrasena se pide al instante ("screenLock delay is immediate").
hs.hotkey.bind({"ctrl", "cmd"}, "l", function()
    hs.caffeinate.lockScreen()
end)

-- Ctrl+Cmd+T abre una ventana nueva de Ghostty, al estilo del Ctrl+Alt+T de Ubuntu.
-- Si Ghostty no esta abierto, lanzarlo ya crea la primera ventana; si lo esta, se pide
-- una ventana nueva por el menu en vez de limitarse a traerlo al frente.
hs.hotkey.bind({"ctrl", "cmd"}, "t", function()
    local ghostty = hs.application.get("com.mitchellh.ghostty")
    if not ghostty then
        hs.application.launchOrFocusByBundleID("com.mitchellh.ghostty")
        return
    end
    ghostty:activate()
    ghostty:selectMenuItem({"File", "New Window"})
end)

-- Copiar, pegar, cortar y deshacer tambien con Ctrl, ademas del Cmd nativo, EN TODAS LAS APPS.
-- Y Ctrl+Shift+V pega sin formato.
--
-- Decision explicita del usuario (2026-09-23): lo quiere en cualquier aplicacion, sin excepciones.
-- El precio, que conoce: en un terminal Ctrl+C ya NO interrumpe el proceso en ejecucion, porque
-- se convierte en copiar antes de que el shell lo reciba. Un comando colgado hay que cortarlo
-- de otra forma (cerrar la pestana, o cambiar el caracter de interrupcion con `stty intr`).
-- Lo mismo con Ctrl+Z: en un terminal ya NO suspende el proceso (SIGTSTP), se convierte en
-- deshacer. Ctrl+Shift+V en cambio coincide con el pegar de los terminales de Linux.
-- Ctrl+B tampoco llega al terminal: deja de ser el prefijo de tmux y el "atras un caracter"
-- de readline.
-- Y Ctrl+A ya no lleva al principio de la linea, ni en el terminal (readline) ni en los campos
-- de texto de macOS, que tambien lo usaban asi. Para eso queda Cmd+Flecha izquierda o Inicio.
--
-- Para recuperar el comportamiento normal en una app basta con volver a ponerla en la lista:
--   CLIPBOARD_PASSTHROUGH_APPS = { ["Terminal"] = true, ["iTerm2"] = true, ["Cursor"] = true }
--
-- Desde 2026-12-11 Karabiner-Elements (karabiner/karabiner.json) hace antes los cambios simples
-- (Ctrl+C/V/X/Z/A/B, Ctrl+flechas, Ctrl+Retroceso), porque con la entrada segura puesta esta tap
-- no ve el teclado. Con Karabiner activo aqui solo llegan Cmd+C/X (el menu de Cursor, abajo) y
-- Ctrl+Shift+V; lo de esta tabla queda de reserva si Karabiner no esta corriendo.
local CLIPBOARD_REMAP_ENABLED = true
local CLIPBOARD_PASSTHROUGH_APPS = {}

-- Tecla -> que hacer con Ctrl a secas (plain) y con Ctrl+Shift (shift).
-- Ctrl+Z deshace y Ctrl+A selecciona todo (anadidos 2026-09-23). Ctrl+Shift+V pega sin
-- formato, como en Linux.
local clipboardShortcuts = {
    [hs.keycodes.map.c] = { plain = "c" },
    [hs.keycodes.map.v] = { plain = "v", shift = "plainpaste" },
    [hs.keycodes.map.x] = { plain = "x" },
    [hs.keycodes.map.z] = { plain = "z" },
    [hs.keycodes.map.a] = { plain = "a" },
    -- Ctrl+B pone en negrita el texto seleccionado, como en Windows y Ubuntu (2026-09-24).
    [hs.keycodes.map.b] = { plain = "b" },

    -- Moverse y seleccionar por palabras con Ctrl, como en Ubuntu y Windows (2026-09-24). En
    -- macOS eso es Option: Ctrl+flecha -> Option+flecha, Ctrl+Shift+flecha -> Option+Shift+flecha.
    -- Posible desde que Ctrl+flecha dejo de cambiar de escritorio (ahora es Ctrl+Cmd+flecha) y
    -- Ctrl+Shift+flecha dejo de mover ventanas (ahora es Ctrl+Cmd+Shift+flecha).
    -- Una accion en tabla es { modificadores, tecla }; una en texto es Cmd+tecla.
    [hs.keycodes.map.left]  = { plain = { { "alt" }, "left" },  shift = { { "alt", "shift" }, "left" } },
    [hs.keycodes.map.right] = { plain = { { "alt" }, "right" }, shift = { { "alt", "shift" }, "right" } },
    -- Ctrl+Retroceso borra la palabra anterior, como en Windows y Ubuntu (2026-09-24). En macOS es
    -- Option+Retroceso.
    [hs.keycodes.map.delete] = { plain = { { "alt" }, "delete" } },
}

-- Las flechas llegan siempre con la bandera fn puesta (el teclado las marca asi), de modo que
-- para ellas fn no significa "otro atajo" y no se puede usar para descartarlas.
local arrowKeyCodes = {
    [hs.keycodes.map.left] = true,
    [hs.keycodes.map.right] = true,
}

-- Pegar sin formato, igual en todas las apps.
--
-- macOS no tiene un atajo universal para esto: Chrome y las apps nativas usan Cmd+Alt+Shift+V,
-- Slack usa Cmd+Shift+V, y Cursor/VS Code no tienen ninguno. En vez de mantener una tabla por
-- app, se deja en el portapapeles solo el texto, se pega con Cmd+V normal, y despues se
-- restaura el contenido original con todos sus formatos, para que el siguiente Ctrl+V vuelva a
-- pegar con formato.
--
-- La restauracion espera un poco porque la app lee el portapapeles de forma asincrona tras
-- recibir Cmd+V; restaurar al instante haria que pegase el contenido con formato. Y solo se
-- restaura si nadie ha tocado el portapapeles entretanto: si copias algo en ese margen, gana
-- lo que copiaste.
local PLAIN_PASTE_RESTORE_DELAY = 0.4

-- Deja en el portapapeles solo el texto y programa la restauracion del contenido original. El
-- Cmd+V que lo pega lo emite quien llama.
local function preparePlainPaste()
    local text = hs.pasteboard.readString()
    -- Sin texto (una imagen, un fichero): no hay formato que quitar, pegado normal.
    if not text then return end
    local saved = hs.pasteboard.readAllData()
    hs.pasteboard.setContents(text)
    local ours = hs.pasteboard.changeCount()
    hs.timer.doAfter(PLAIN_PASTE_RESTORE_DELAY, function()
        if saved and hs.pasteboard.changeCount() == ours then
            hs.pasteboard.writeAllData(saved)
        end
    end)
end

-- Pulsar y soltar, con exactamente estos modificadores.
local function keyEvents(mods, key)
    return {
        hs.eventtap.event.newKeyEvent(mods, key, true),
        hs.eventtap.event.newKeyEvent(mods, key, false),
    }
end

-- Modificar las banderas del evento con setFlags y dejarlo pasar NO funciona: el sistema lo
-- entrega con el Ctrl original. Hay que consumirlo y poner otro en su lugar.
--
-- El sustituto se devuelve desde la propia tap, que lo inserta en el mismo punto del flujo
-- (2026-10-08). Asi llega a quien iba a recibir la tecla original, con sus banderas tal cual,
-- sin fusionarse con el Ctrl que sigue pulsado. Antes se enviaba con keyStroke al PID de la
-- app en primer plano, y fallaba en todo lo que tiene el foco del teclado sin ser esa app:
-- Spotlight (medido: Ctrl+C copio de Chrome, que estaba detras), los dialogos de Abrir y
-- Guardar (son otro proceso) y los paneles flotantes como Raycast o 1Password.
-- Copiar y cortar por el menu Edit en las apps donde Cmd+C / Cmd+X no llegan (2026-11-11).
--
-- En Cursor, con el foco dentro de un webview (el cuadro del prompt de Claude Code, por ejemplo),
-- Cmd+C y Cmd+X no hacen nada: el portapapeles no cambia. Medido con "Developer: Toggle Keyboard
-- Shortcuts Troubleshooting": Cmd+A llega al servicio de atajos de Cursor y Cmd+C ni aparece.
-- Cmd+V si funciona. Pulsar Edit > Copy en el menu hace la copia nativa de Electron y funciona
-- en el webview, en el editor y en el terminal. Asi que en estas apps, en vez de enviar la
-- tecla, se pulsa el menu. Vale para Ctrl+C (lo de arriba) y tambien para el Cmd+C nativo.
--
-- Solo si el foco del teclado es de esa app: con Spotlight o un dialogo de Guardar abiertos
-- encima, Cursor sigue siendo la app de delante, pero la copia es de ellos.
local MENU_CLIPBOARD_APPS = {
    ["Cursor"] = { c = { "Edit", "Copy" }, x = { "Edit", "Cut" } },
}
local menuClipboardAX = hs.axuielement.systemWideElement()
menuClipboardAX:setTimeout(0.2)

-- Devuelve la app y la ruta del menu si la tecla (letra "c" o "x") va por el menu.
local function menuClipboardTarget(letter)
    local app = hs.application.frontmostApplication()
    local paths = app and MENU_CLIPBOARD_APPS[app:name()]
    local path = paths and paths[letter]
    if not path then return nil end
    -- Cursor (Electron) a menudo no contesta a AXFocusedApplication (devuelve nil, medido): sin
    -- respuesta se da por buena la app de delante. Solo se descarta el menu si el foco es,
    -- con seguridad, de otro proceso.
    local ok, focused = pcall(function() return menuClipboardAX:attributeValue("AXFocusedApplication") end)
    if ok and focused and focused:pid() ~= app:pid() then return nil end
    return app, path
end

-- Pulsa el menu fuera de la tap: una llamada de Accessibility dentro del callback puede
-- tardar lo bastante como para que macOS desactive la tap.
local function pressMenuLater(app, path)
    hs.timer.doAfter(0, function() app:selectMenuItem(path) end)
end

local menuClipboardLetters = {
    [hs.keycodes.map.c] = "c",
    [hs.keycodes.map.x] = "x",
}

clipboardTap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(event)
    if not CLIPBOARD_REMAP_ENABLED then return false end

    local flags = event:getFlags()

    -- Cmd+C / Cmd+X nativos (Alt+C / Alt+X en un teclado de Windows en modo Mac).
    local letter = menuClipboardLetters[event:getKeyCode()]
    if letter and flags.cmd and not (flags.ctrl or flags.alt or flags.shift or flags.fn) then
        local app, path = menuClipboardTarget(letter)
        if app then
            pressMenuLater(app, path)
            return true
        end
        return false
    end

    local entry = clipboardShortcuts[event:getKeyCode()]
    if not entry then return false end

    -- Ctrl, o Ctrl+Shift. Con Cmd, Alt o Fn encima es otro atajo distinto y no nos corresponde
    -- (salvo fn en las flechas, que siempre la llevan).
    local fnMatters = not arrowKeyCodes[event:getKeyCode()]
    if not flags.ctrl or flags.cmd or flags.alt or (fnMatters and flags.fn) then return false end

    local action = flags.shift and entry.shift or (not flags.shift and entry.plain)
    if not action then return false end

    if next(CLIPBOARD_PASSTHROUGH_APPS) then
        local app = hs.application.frontmostApplication()
        if app and CLIPBOARD_PASSTHROUGH_APPS[app:name()] then return false end
    end

    if action == "plainpaste" then
        preparePlainPaste()
        return true, keyEvents({ "cmd" }, "v")
    end
    if type(action) == "table" then
        return true, keyEvents(action[1], action[2])
    end
    if action == "c" or action == "x" then
        local app, path = menuClipboardTarget(action)
        if app then
            pressMenuLater(app, path)
            return true
        end
    end
    return true, keyEvents({ "cmd" }, action)
end)

clipboardTap:start()

-- Borrar en Finder con Supr y Shift+Supr, como en Ubuntu (2026-09-24).
--   Supr        -> mover a la Papelera        (Cmd+Retroceso en macOS)
--   Shift+Supr  -> eliminar inmediatamente    (Option+Cmd+Retroceso), que pide confirmacion
--
-- Solo en Finder, y nunca mientras se esta escribiendo: renombrando un archivo o en el buscador,
-- Supr tiene que seguir borrando el caracter de la derecha. Eso se decide preguntando por
-- accesibilidad que elemento tiene el foco; si es un campo de texto, no se toca nada.
--
-- Supr llega con la bandera fn puesta, igual que las flechas, asi que fn no descarta el evento.
local FINDER_DELETE_ENABLED = true

local function finderIsEditingText()
    local ok, focused = pcall(function()
        return hs.axuielement.systemWideElement():attributeValue("AXFocusedUIElement")
    end)
    if not ok or not focused then return false end
    local role = focused:attributeValue("AXRole")
    return role == "AXTextField" or role == "AXTextArea" or role == "AXComboBox" or role == "AXSearchField"
end

finderDeleteTap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(event)
    if not FINDER_DELETE_ENABLED then return false end
    if event:getKeyCode() ~= hs.keycodes.map.forwarddelete then return false end

    local flags = event:getFlags()
    if flags.cmd or flags.alt or flags.ctrl then return false end

    local app = hs.application.frontmostApplication()
    if not app or app:bundleID() ~= "com.apple.finder" then return false end
    if finderIsEditingText() then return false end

    if flags.shift then
        hs.eventtap.keyStroke({ "alt", "cmd" }, "delete", 0, app)
    else
        hs.eventtap.keyStroke({ "cmd" }, "delete", 0, app)
    end
    return true
end)

finderDeleteTap:start()

-- La tecla Impr Pant abre el recorte, lo guarda Y lo copia al portapapeles.
--
-- macOS no tiene concepto de tecla Impr Pant. Lo que hace el teclado usado aqui en su capa Mac
-- es emitir Cmd+Shift+3, que es el atajo nativo de "captura de pantalla completa a fichero".
-- Medido con un sniffer de eventos: cuatro pulsaciones, cuatro Cmd+Shift+3 limpios. No es una
-- tecla desconocida, es un atajo corriente, y por eso se puede interceptar como cualquier otro.
--
-- Lo que se quiere es distinto de lo que hace ese atajo: recorte en vez de pantalla entera,
-- y las DOS salidas a la vez, fichero y portapapeles.
--
-- screencapture no sabe hacer las dos cosas de una vez: -c manda al portapapeles e ignora la
-- ruta del fichero. Asi que se captura a fichero y despues se carga ese fichero al
-- portapapeles. El orden importa: el fichero es el original, el portapapeles es la copia.
--
-- Sin -x, para que suene el obturador. Ese sonido es la confirmacion de que la captura se hizo,
-- que es justo lo que se echa en falta cuando el resultado es invisible por irse al portapapeles.
--
-- Devolver true consume el evento y macOS ya no dispara su propia captura. Comprobado con
-- numeros, no por impresion: cuatro pulsaciones, cuatro intercepciones, y el Escritorio se
-- quedo en 34 ficheros antes y 34 despues, con un PNG en el portapapeles.
--
-- Esta via se eligio frente a reasignar los atajos de sistema (symbolichotkeys), que tambien
-- era posible, porque es reversible borrando estas lineas y no toca nada del sistema. Editar
-- symbolichotkeys ya nos rompio cosas una vez: ver el aviso sobre `noswoosh setup` y los
-- atajos 79 y 81 en docs/macos-27-notes.md.
local SCREENSHOT_REMAP_ENABLED = true
local SCREENSHOT_SOUND = true

-- Se lee del mismo ajuste del sistema que escribe bin/apply.sh, en vez de repetir la ruta aqui:
-- dos copias del mismo dato acaban discrepando. Se evalua una vez al cargar, asi que si cambias
-- la carpeta hay que recargar Hammerspoon.
local SCREENSHOT_DIR = (function()
    local out = hs.execute("defaults read com.apple.screencapture location 2>/dev/null")
    local dir = out and out:gsub("%s+$", "") or ""
    if dir == "" then dir = os.getenv("HOME") .. "/Desktop" end
    return dir
end)()

-- screencapture NO crea la carpeta que falta: vuelve a guardar en el Escritorio sin decir nada,
-- que se parece exactamente a que el ajuste se haya ignorado.
if not hs.fs.attributes(SCREENSHOT_DIR) then
    hs.fs.mkdir(SCREENSHOT_DIR)
end

-- El mismo formato de nombre que usa macOS, para que las capturas de la tecla y las de los
-- atajos nativos se ordenen juntas en la carpeta.
local function screenshotPath()
    return string.format("%s/Screenshot %s.png", SCREENSHOT_DIR, os.date("%Y-%m-%d at %H.%M.%S"))
end

-- Autorreparacion (2026-11-26). La copia al portapapeles se rompio tres veces en una semana
-- (20-nov, 23-nov, 26-nov), las dos primeras por cambios de formato de macOS 27.2.1, la
-- tercera sin rastro. Por eso ahora cada paso se comprueba, se repara solo si puede, y deja
-- constancia en ~/Library/Logs/Hammerspoon/screenshots.log para que el siguiente fallo tenga
-- datos en vez de suposiciones:
--   1. Tras copiar se lee el portapapeles: si no hay public.png con los mismos bytes que el
--      fichero, se reintenta, y despues se copia por otra via (osascript, que no usa
--      hs.pasteboard). Si tampoco, aviso en pantalla.
--   2. Cada minuto se revisan los permisos (Grabacion de pantalla, Accesibilidad) y la
--      carpeta; un permiso perdido no se puede reparar desde aqui, pero se avisa.
--
-- NO hay nada en la tecla de pegar (2026-11-27). Una tap que vigilaba Ctrl+V / Cmd+V para
-- reponer la imagen (PR #12) coincidio con que el teclado dejara de pegar capturas en todas
-- las apps, mientras el boton derecho > Pegar seguia funcionando; con esa tap apagada, Ctrl+V
-- y Cmd+V volvieron a pegar en la misma prueba. No se llego a ver el mecanismo (la tap no
-- tocaba el portapapeles), pero no vuelvas a poner codigo en la ruta del pegado sin un A/B.
local SHOT_LOG = os.getenv("HOME") .. "/Library/Logs/Hammerspoon/screenshots.log"
local SHOT_LOG_MAX_BYTES = 512 * 1024
local SHOT_FILE_WAIT_TRIES = 30      -- 30 x 100 ms: lo que puede tardar en verse el fichero
local SHOT_COPY_TRIES = 3

hs.fs.mkdir(os.getenv("HOME") .. "/Library/Logs/Hammerspoon")

local function shotLog(msg)
    local size = hs.fs.attributes(SHOT_LOG, "size")
    if size and size > SHOT_LOG_MAX_BYTES then os.rename(SHOT_LOG, SHOT_LOG .. ".1") end
    local f = io.open(SHOT_LOG, "a")
    if not f then return end
    f:write(os.date("%Y-%m-%d %H:%M:%S "), msg, "\n")
    f:close()
end

local function pasteboardTypes()
    return table.concat(hs.pasteboard.contentTypes() or {}, ",")
end

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("a")
    f:close()
    return data
end

-- El portapapeles tiene esta captura si su public.png mide lo mismo que el fichero. Comparar
-- el tamano basta y no copia megas dentro de la tap.
local function pasteboardHoldsShot(png)
    local data = hs.pasteboard.readDataForUTI(nil, "public.png")
    return data ~= nil and #data == #png
end

-- Solo public.png, igual que la captura nativa al portapapeles en macOS 27.2.1 (medido
-- 2026-11-23: screencapture -c deja un unico item con public.png). macOS convierte a TIFF,
-- JPEG, etc. para quien lo pida. Antes se escribia TIFF (por writeObjects) y PNG detras, y
-- Cmd+V dejo de pegar en algunas apps aunque el boton derecho > Pegar si funcionaba.
local function writeShot(png)
    hs.pasteboard.writeDataForUTI(nil, "public.png", png, false)
end

-- Segunda via, independiente de hs.pasteboard, por si una actualizacion de macOS o de
-- Hammerspoon rompe la primera. Asincrona: no bloquea Hammerspoon mientras corre.
local function copyShotViaOsascript(path, png)
    local script = 'set the clipboard to (read (POSIX file "' .. path .. '") as «class PNGf»)'
    runTask("/usr/bin/osascript", { "-e", script }, function(code)
        if code == 0 and pasteboardHoldsShot(png) then
            shotLog("REPARADA via osascript | tipos=" .. pasteboardTypes())
        else
            shotLog("FALLO copia tambien via osascript (exit " .. tostring(code) .. ") | tipos="
                .. pasteboardTypes())
            hs.alert.show("Captura guardada, pero no se ha podido copiar al portapapeles")
        end
    end)
end

-- Si se cancela con Esc, screencapture no escribe nada. En ese caso no se toca el portapapeles:
-- machacarlo con la captura anterior seria peor que no hacer nada.
local function copyShotToPasteboard(path, attempt)
    attempt = attempt or 1
    if not hs.fs.attributes(path) then
        -- El fichero puede verse un poco despues de que el proceso termine. Antes se esperaban
        -- 0,3 s; ahora hasta 3 s antes de darlo por cancelado.
        if attempt < SHOT_FILE_WAIT_TRIES then
            hs.timer.doAfter(0.1, function() copyShotToPasteboard(path, attempt + 1) end)
        else
            shotLog("sin fichero: cancelada con Esc o screencapture fallo | " .. path)
        end
        return
    end
    local png = readFile(path)
    if not png or #png == 0 then
        shotLog("FALLO no se puede leer el fichero | " .. path)
        return
    end
    for try = 1, SHOT_COPY_TRIES do
        writeShot(png)
        if pasteboardHoldsShot(png) then
            shotLog(string.format("copiada (intento %d, %d bytes) | tipos=%s | %s", try, #png,
                pasteboardTypes(), path))
            return
        end
    end
    shotLog("FALLO tras " .. SHOT_COPY_TRIES .. " intentos con hs.pasteboard | tipos="
        .. pasteboardTypes() .. " | probando osascript")
    copyShotViaOsascript(path, png)
end

-- Paso 2: permisos y carpeta. Un permiso retirado (una actualizacion de macOS lo hace a veces)
-- solo lo devuelve una persona en Ajustes del Sistema, asi que se avisa una vez por hora.
local shotHealthWarnedAt = 0

local function checkScreenshotHealth()
    local problems = {}
    if not hs.screenRecordingState() then
        problems[#problems + 1] = "falta el permiso de Grabacion de pantalla"
    end
    if not hs.accessibilityState() then
        problems[#problems + 1] = "falta el permiso de Accesibilidad"
    end
    if not hs.fs.attributes(SCREENSHOT_DIR) then
        hs.fs.mkdir(SCREENSHOT_DIR)
        shotLog("REPARADA carpeta de capturas recreada: " .. SCREENSHOT_DIR)
    end
    if #problems == 0 then return true end
    local now = hs.timer.secondsSinceEpoch()
    if now - shotHealthWarnedAt > 3600 then
        shotHealthWarnedAt = now
        local msg = "Capturas: " .. table.concat(problems, " y ") .. " (Ajustes > Privacidad)"
        shotLog("AVISO " .. msg)
        hs.alert.show("Hammerspoon. " .. msg, 8)
    end
    return false
end

screenshotTap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(event)
    if not SCREENSHOT_REMAP_ENABLED then return false end

    if event:getKeyCode() ~= hs.keycodes.map["3"] then return false end

    -- Exactamente Cmd+Shift, ni mas ni menos. Ctrl+Cmd+Shift+3 es el atajo nativo de pantalla
    -- entera al portapapeles, y sigue siendo suyo.
    local flags = event:getFlags()
    if not (flags.cmd and flags.shift) or flags.ctrl or flags.alt or flags.fn then return false end

    screenshotCrop()
    return true
end)

-- Recortar, guardar y copiar. Global: desde 2026-12-11 Karabiner-Elements se queda la tecla
-- Imprimir pantalla (Cmd+Shift+3) y llama a esto con `hs -c 'screenshotCrop()'`, porque con la
-- entrada segura puesta screenshotTap no ve el teclado. La tap queda de reserva sin Karabiner.
function screenshotCrop()
    local path = screenshotPath()
    local args = { "-i" }
    if not SCREENSHOT_SOUND then args[#args + 1] = "-x" end
    args[#args + 1] = path

    shotLog("tecla | " .. path)
    runTask("/usr/sbin/screencapture", args, function(code, _, stderr)
        if code ~= 0 then
            shotLog("screencapture exit " .. tostring(code) .. " " .. tostring(stderr or ""):gsub("%s+$", ""))
        end
        copyShotToPasteboard(path)
    end)
    return path
end

screenshotTap:start()

checkScreenshotHealth()
screenshotHealthTimer = hs.timer.doEvery(60, checkScreenshotHealth)

-- Expuesto para probar desde la terminal:
--   hs -c "return screenshotSelfHeal.copy('<ruta a un png>')"
--   hs -c "return screenshotSelfHeal.health()"
screenshotSelfHeal = {
    copy = copyShotToPasteboard,
    health = checkScreenshotHealth,
    viaOsascript = function(path) copyShotViaOsascript(path, readFile(path)) end,
    log = SHOT_LOG,
}

-- Cambiar de escritorio haciendo scroll con el raton encima del Dock (estilo Ubuntu).
-- Con DOCK_SCROLL_ENABLED = false no se crea la tap y la rueda queda como la trae macOS.

local dockAutohide = hs.execute("defaults read com.apple.dock autohide 2>/dev/null"):match("1") ~= nil

local function dockZone(screen)
    local full = screen:fullFrame()
    local usable = screen:frame()
    -- El Dock visible recorta la parte inferior del area utilizable; esa franja es su zona.
    local reserved = (full.y + full.h) - (usable.y + usable.h)

    if reserved > 2 then
        return full.x, full.x + full.w, full.y + full.h - reserved, full.y + full.h
    end
    -- Con el Dock oculto no reserva espacio, asi que usamos el borde inferior de la pantalla.
    if dockAutohide then
        return full.x, full.x + full.w, full.y + full.h - DOCK_FALLBACK_STRIP, full.y + full.h
    end
    return nil
end

local function mouseOverDock()
    local screen = hs.mouse.getCurrentScreen()
    if not screen then return false end

    local left, right, top, bottom = dockZone(screen)
    if not left then return false end

    local pos = hs.mouse.absolutePosition()
    return pos.x >= left and pos.x <= right and pos.y >= top and pos.y <= bottom
end

local lastSwitch = 0

dockScrollTap = DOCK_SCROLL_ENABLED and hs.eventtap.new({ hs.eventtap.event.types.scrollWheel }, function(event)
    if not mouseOverDock() then return false end

    local delta = event:getProperty(hs.eventtap.event.properties.scrollWheelEventDeltaAxis1)
    -- Devolvemos true siempre que el raton este sobre el Dock para que macOS no
    -- dispare ademas su propio Expose de aplicacion con el mismo gesto.
    if delta == 0 then return true end

    -- Un solo giro de rueda emite varios eventos; sin esta pausa saltaria varios escritorios.
    local now = hs.timer.secondsSinceEpoch()
    if now - lastSwitch < SCROLL_COOLDOWN then return true end
    lastSwitch = now

    local direction = (delta > 0) and -1 or 1
    if SCROLL_INVERT then direction = -direction end
    pressSpaceShortcut(direction)

    return true
end) or nil

if dockScrollTap then dockScrollTap:start() end

-- Expuesto para probar desde la terminal: hs -c "dockScroll.switch(1)"
dockScroll = {
    switch = pressSpaceShortcut,
    hint = showSwitchHint,
    hintState = function()
        return {
            canvases = hintCanvases and #hintCanvases or 0,
            running = hintTimer ~= nil,
        }
    end,
    moveWindow = moveFocusedWindowToSpace,
    grabPoint = grabPoint,
    moveScreen = moveWindowToScreen,
    overDock = mouseOverDock,
    zone = dockZone,
}

-- macOS apaga una tap sin avisar si un callback tarda demasiado, y Hammerspoon no la vuelve a
-- encender. Desde fuera parece que Ctrl+C "a veces" no funciona. Se revisan cada pocos
-- segundos y se reactivan. Global para que el recolector de basura no se lleve el temporizador.
tapWatchdog = hs.timer.doEvery(3, function()
    for _, tap in pairs({ clipboardTap, tileTap, finderDeleteTap, screenshotTap, dockScrollTap }) do
        if not tap:isEnabled() then tap:start() end
    end
end)

-- Entrada segura atascada (2026-11-27 y 11-28): tras bloquear la pantalla, loginwindow a veces
-- se queda con la entrada segura al desbloquear. Ninguna tap ve el teclado: Ctrl+C/V, mover
-- ventanas y la captura fallan a la vez sin ningun error. Solo lo arregla una persona
-- bloqueando y desbloqueando, asi que se avisa con el remedio. Otra app que la retenga mucho
-- rato (un campo de contrasena, la entrada segura de una terminal) tambien se avisa.
local SECURE_INPUT_ALERT_EVERY = 600
local secureInputState = { pid = nil, checks = 0, warnedAt = 0 }

local function secureInputHolder()
    local out = hs.execute("/usr/sbin/ioreg -d1 -l -w0") or ""
    if out:find('"CGSSessionScreenIsLocked"=Yes') then return nil, true end
    local pid = tonumber(out:match('"kCGSSessionSecureInputPID"=(%d+)'))
    if not pid then return nil, false end
    local name = (hs.execute("/bin/ps -o comm= -p " .. pid) or ""):match("([^/\n]+)%s*$")
    return { pid = pid, name = name or ("pid " .. pid) }, false
end

local function checkSecureInput()
    if not hs.eventtap.isSecureInputEnabled() then
        secureInputState.pid, secureInputState.checks = nil, 0
        return nil
    end
    local holder, locked = secureInputHolder()
    if locked or not holder then return holder end
    if holder.pid ~= secureInputState.pid then
        secureInputState.pid, secureInputState.checks = holder.pid, 0
    end
    secureInputState.checks = secureInputState.checks + 1
    local stuckAfter = holder.name == "loginwindow" and 2 or 6
    local now = hs.timer.secondsSinceEpoch()
    if secureInputState.checks >= stuckAfter and now - secureInputState.warnedAt > SECURE_INPUT_ALERT_EVERY then
        secureInputState.warnedAt = now
        local msg = holder.name == "loginwindow"
            and "Atajos sin respuesta: macOS dejo la entrada segura puesta. Bloquea y desbloquea la pantalla (Ctrl+Cmd+Q)"
            or ("Atajos sin respuesta: " .. holder.name .. " tiene la entrada segura (campo de contrasena o ajuste de la app)")
        shotLog("AVISO entrada segura retenida por " .. holder.name .. " (pid " .. holder.pid .. ")")
        hs.alert.show(msg, 10)
    end
    return holder
end

secureInputTimer = hs.timer.doEvery(20, checkSecureInput)
secureInputWatcher = hs.caffeinate.watcher.new(function(event)
    if event == hs.caffeinate.watcher.screensDidUnlock then
        secureInputState.warnedAt = 0
        hs.timer.doAfter(5, checkSecureInput)
    end
end)
secureInputWatcher:start()
-- Probar: hs -c "return hs.inspect(secureInputCheck())"
secureInputCheck = checkSecureInput

-- spaceswitch es imprescindible: mueve ventanas entre escritorios y es el respaldo si falta
-- noswoosh. cliclick ya no se usa en tiempo de ejecucion desde 2026-09-24.
if not hs.fs.attributes(SPACESWITCH) then
    hs.alert.show("Falta helper/spaceswitch: ejecuta bin/apply.sh del repo")
else
    hs.alert.show(DOCK_SCROLL_ENABLED and "Hammerspoon: scroll sobre el Dock cambia de escritorio"
        or "Hammerspoon cargado")
end

-- Modulos privados opcionales: cada *.lua de <repo>/personal/hammerspoon/ (en .gitignore) se
-- carga al final, en orden alfabetico, para lo que es solo de esta maquina (rutas propias,
-- herramientas del trabajo). Un modulo que falla se avisa y no tumba el resto de la config.
personalModules = {}
if REPO then
    local dir = REPO .. "/personal/hammerspoon"
    if hs.fs.attributes(dir, "mode") == "directory" then
        local files = {}
        for f in hs.fs.dir(dir) do
            if f:match("^[^.].*%.lua$") then table.insert(files, f) end
        end
        table.sort(files)
        for _, f in ipairs(files) do
            local ok, err = pcall(dofile, dir .. "/" .. f)
            personalModules[f] = ok and "loaded" or tostring(err)
            if not ok then
                print("personal/hammerspoon/" .. f .. ": " .. tostring(err))
                hs.alert.show("personal/hammerspoon/" .. f .. " no carga: mira la consola")
            end
        end
    end
end
