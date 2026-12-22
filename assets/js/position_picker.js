const clamp = (v) => Math.min(100, Math.max(0, v)).toFixed(2)
const byId = (id) => document.getElementById(id)

export const PositionPicker = {
  mounted() {
    this.el.addEventListener("mousedown", (e) => e.detail > 1 && e.preventDefault())
    this.el.addEventListener("click", (e) => this.onClick(e))
    this.handleEvent("position_cleared", ({ x, y, canteen }) => {
      const [xIn, yIn, cIn] = ["x-pos-input", "y-pos-input", "canteen-input"].map(byId)
      if (xIn && x !== undefined) xIn.value = x
      if (yIn && y !== undefined) yIn.value = y
      if (cIn && canteen !== undefined) cIn.value = canteen
      this.sync()
      yIn?.dispatchEvent(new Event("input", { bubbles: false }))
    })
    this.sync()
  },

  updated() {
    this.sync()
  },

  onClick(e) {
    const canteen = this.el.dataset.canteen
    const [xIn, yIn, cIn] = ["x-pos-input", "y-pos-input", "canteen-input"].map(byId)
    if (cIn && canteen) cIn.value = canteen

    if (e.detail === 1) {
      const r = this.el.getBoundingClientRect()
      if (!r.width || !r.height) return
      if (xIn) xIn.value = clamp(((e.clientX - r.left) / r.width) * 100)
      if (yIn) yIn.value = clamp(((e.clientY - r.top) / r.height) * 100)
      this.sync()
      // Non-bubbling so SharePosition updates without triggering phx-change on #pos-form
      yIn?.dispatchEvent(new Event("input", { bubbles: false }))
    } else if (e.detail === 2) {
      byId("set-position")?.click()
    }
  },

  sync() {
    const indicator = byId("new-position-indicator")
    const [xIn, yIn, cIn] = ["x-pos-input", "y-pos-input", "canteen-input"].map(byId)
    if (!indicator || !xIn || !yIn || !cIn) return

    indicator.style.left = `${xIn.value}%`
    indicator.style.top = `${yIn.value}%`
    indicator.classList.toggle("hidden", cIn.value !== this.el.dataset.canteen)
  },
}
