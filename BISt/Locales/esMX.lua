BIStAddon = BIStAddon or {}
BIStAddon.translations = BIStAddon.translations or {}
BIStAddon.translations.esMX = {
    nativeName = "Español (Latinoamérica)",
    ["Settings"] = "Configuración",
    ["Empty"] = "El autor aún no agregó objetos a esta pestaña.",
    ["Load"] = "Haz clic en «Importar» para cargar las listas.",
    ["HowPaste"] = "Haz clic en «Importar». Abre el enlace, copia todo el texto (Ctrl+A, Ctrl+C), pégalo y haz clic en «Aplicar».",
    ["HowFile"] = "Reemplaza AutoData.lua en _forever_/Interface/AddOns/BISt. Escribe /reload o entra al juego.",
    ["Received"] = "Se pegaron %d caracteres. Haz clic en «Aplicar».",
    ["Imported"] = "Se importó %s / %s.",
    ["FileLoaded"] = "Se cargaron %d listas de AutoData.lua.",
}
setmetatable(BIStAddon.translations.esMX, {__index = BIStAddon.translations.esES})
