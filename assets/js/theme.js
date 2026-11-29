const colorPreference = window.matchMedia("(prefers-color-scheme: dark)")

function setTheme(theme) {
  const root = document.documentElement
  if (theme === "system") {
    localStorage.removeItem("phx:theme")
    root.dataset.theme = colorPreference.matches ? "dark" : "light"
    root.dataset.themeSource = "system"
  } else {
    localStorage.setItem("phx:theme", theme)
    root.dataset.theme = theme
    root.dataset.themeSource = "user"
  }
}

setTheme(localStorage.getItem("phx:theme") || "system")
window.addEventListener("storage", event => {
  if (event.key === "phx:theme") setTheme(event.newValue || "system")
})
window.addEventListener("phx:set-theme", event => setTheme(event.target.dataset.phxTheme))
colorPreference.addEventListener("change", () => {
  if (document.documentElement.dataset.themeSource === "system") setTheme("system")
})
