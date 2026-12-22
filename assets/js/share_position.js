const PLAN_WIDTH = 1200
const PADDING = 28
const HEADER_HEIGHT = 56
const AVATAR_TIMEOUT_MS = 1500

const planImageCache = new Map()
const avatarImageCache = new Map()

function loadImage(src, { crossOrigin = null, timeoutMs = 5000 } = {}) {
  return new Promise((resolve, reject) => {
    const img = new Image()
    if (crossOrigin) img.crossOrigin = crossOrigin
    const timer = setTimeout(() => reject(new Error("Image load timeout")), timeoutMs)
    img.onload = () => { clearTimeout(timer); resolve(img) }
    img.onerror = (err) => { clearTimeout(timer); reject(err) }
    img.src = src
  })
}

async function loadPlanImage(planUrl, targetWidth) {
  const cacheKey = `${planUrl}@${targetWidth}`
  if (planImageCache.has(cacheKey)) return planImageCache.get(cacheKey)

  const promise = (async () => {
    if (planUrl.split("?")[0].toLowerCase().endsWith(".svg")) {
      const response = await fetch(planUrl)
      if (!response.ok) throw new Error(`Failed to fetch plan SVG: ${response.status}`)

      const doc = new DOMParser().parseFromString(await response.text(), "image/svg+xml")
      const svgEl = doc.documentElement
      const parts = (svgEl.getAttribute("viewBox") || "").trim().split(/[\s,]+/).map(Number)
      const aspectRatio = parts.length === 4 && parts[2] > 0 && parts[3] > 0 ? parts[3] / parts[2] : 1
      const targetHeight = Math.round(targetWidth * aspectRatio)

      svgEl.setAttribute("width", String(targetWidth))
      svgEl.setAttribute("height", String(targetHeight))

      const blob = new Blob([new XMLSerializer().serializeToString(svgEl)], {
        type: "image/svg+xml;charset=utf-8",
      })
      const objectUrl = URL.createObjectURL(blob)
      try {
        return { img: await loadImage(objectUrl), width: targetWidth, height: targetHeight }
      } finally {
        URL.revokeObjectURL(objectUrl)
      }
    }

    const img = await loadImage(planUrl, { crossOrigin: "anonymous" })
    const aspectRatio = img.naturalWidth > 0 ? img.naturalHeight / img.naturalWidth : 1
    return { img, width: targetWidth, height: Math.round(targetWidth * aspectRatio) }
  })().catch((err) => {
    planImageCache.delete(cacheKey)
    throw err
  })

  planImageCache.set(cacheKey, promise)
  return promise
}

function loadAvatarImage(avatarUrl) {
  if (!avatarUrl) return Promise.resolve(null)
  if (!avatarImageCache.has(avatarUrl)) {
    avatarImageCache.set(
      avatarUrl,
      loadImage(avatarUrl, { crossOrigin: "anonymous", timeoutMs: AVATAR_TIMEOUT_MS }).catch(() => null)
    )
  }
  return avatarImageCache.get(avatarUrl)
}

function drawUserMarker(ctx, cx, cy, radius, avatarImg, userName) {
  // Subtle drop shadow + white outer halo for visibility over floor plan lines
  ctx.save()
  ctx.shadowColor = "rgba(0, 0, 0, 0.3)"
  ctx.shadowBlur = 18
  ctx.shadowOffsetY = 5
  ctx.beginPath()
  ctx.arc(cx, cy, radius + 10, 0, Math.PI * 2)
  ctx.fillStyle = "#ffffff"
  ctx.fill()
  ctx.restore()

  // Blue ring matching the UI's ring-blue-600
  ctx.beginPath()
  ctx.arc(cx, cy, radius + 6, 0, Math.PI * 2)
  ctx.fillStyle = "#2563eb"
  ctx.fill()

  // Circular clip for avatar or fallback initial
  ctx.save()
  ctx.beginPath()
  ctx.arc(cx, cy, radius, 0, Math.PI * 2)
  ctx.clip()

  if (avatarImg?.naturalWidth > 0 && avatarImg.naturalHeight > 0) {
    const scale = Math.max((radius * 2) / avatarImg.naturalWidth, (radius * 2) / avatarImg.naturalHeight)
    const drawW = avatarImg.naturalWidth * scale
    const drawH = avatarImg.naturalHeight * scale
    ctx.drawImage(avatarImg, cx - drawW / 2, cy - drawH / 2, drawW, drawH)
  } else {
    ctx.fillStyle = "#2563eb"
    ctx.fillRect(cx - radius, cy - radius, radius * 2, radius * 2)
    ctx.fillStyle = "#ffffff"
    ctx.font = `700 ${Math.round(radius * 0.95)}px system-ui, -apple-system, sans-serif`
    ctx.textAlign = "center"
    ctx.textBaseline = "middle"
    ctx.fillText((userName || "").trim().charAt(0).toUpperCase() || "●", cx, cy + 1)
  }

  ctx.restore()
}

async function renderPositionImage({ planUrl, canteenLabel, imageTagline, x, y, avatarUrl, userName }) {
  const [{ img: planImg, width: planW, height: planH }, avatarImg] = await Promise.all([
    loadPlanImage(planUrl, PLAN_WIDTH),
    loadAvatarImage(avatarUrl),
  ])

  const canvas = document.createElement("canvas")
  canvas.width = planW + PADDING * 2
  canvas.height = HEADER_HEIGHT + planH + PADDING * 2
  const ctx = canvas.getContext("2d")

  ctx.fillStyle = "#ffffff"
  ctx.fillRect(0, 0, canvas.width, canvas.height)

  const headerY = PADDING + HEADER_HEIGHT / 2 - 4
  ctx.textBaseline = "middle"
  ctx.fillStyle = "#111827"
  ctx.font = "700 28px system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif"
  ctx.textAlign = "left"
  ctx.fillText(canteenLabel, PADDING, headerY)

  ctx.fillStyle = "#6b7280"
  ctx.font = "500 20px system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif"
  ctx.textAlign = "right"
  ctx.fillText(imageTagline || "mensaplan", canvas.width - PADDING, headerY)

  const planX = PADDING
  const planY = PADDING + HEADER_HEIGHT

  ctx.save()
  ctx.beginPath()
  ctx.roundRect(planX, planY, planW, planH, 10)
  ctx.clip()
  ctx.drawImage(planImg, planX, planY, planW, planH)
  ctx.restore()

  ctx.beginPath()
  ctx.roundRect(planX, planY, planW, planH, 10)
  ctx.strokeStyle = "#6b7280"
  ctx.lineWidth = 3
  ctx.stroke()

  const markerX = planX + (Math.min(100, Math.max(0, x)) / 100) * planW
  const markerY = planY + (Math.min(100, Math.max(0, y)) / 100) * planH
  drawUserMarker(ctx, markerX, markerY, Math.round(planW * 0.048), avatarImg, userName)

  return new Promise((resolve, reject) => {
    canvas.toBlob((blob) => (blob ? resolve(blob) : reject(new Error("Canvas toBlob returned null"))), "image/png")
  })
}

function canSharePayload(payload) {
  if (typeof navigator.canShare !== "function") return true
  try {
    return navigator.canShare(payload)
  } catch {
    return false
  }
}

async function tryNativeShare(file, data) {
  if (typeof navigator.share !== "function") return "unsupported"

  const candidates = [
    data.shareText && { files: [file], title: data.canteenLabel, text: data.shareText },
    { files: [file], title: data.canteenLabel },
    { files: [file] },
  ].filter(Boolean)

  const payload = candidates.find(canSharePayload)
  if (!payload) return "unsupported"

  try {
    await navigator.share(payload)
    return "shared"
  } catch (err) {
    if (err?.name === "AbortError") return "aborted"
    if (payload.text || payload.title) {
      const filesOnly = { files: [file] }
      if (canSharePayload(filesOnly)) {
        try {
          await navigator.share(filesOnly)
          return "shared"
        } catch (retryErr) {
          if (retryErr?.name === "AbortError") return "aborted"
        }
      }
    }
    return "failed"
  }
}

async function tryCopyToClipboard(blob) {
  if (!navigator.clipboard?.write || typeof ClipboardItem === "undefined") return false
  try {
    await navigator.clipboard.write([new ClipboardItem({ "image/png": blob })])
    return true
  } catch {
    return false
  }
}

export const SharePosition = {
  mounted() {
    this._resetTimer = null
    this._prepareTimer = null
    this._busy = false
    this._prepared = null
    this._prepareInFlight = null
    this._previewObjectUrl = null

    this._onClick = () => this.handleShare()
    this._onPositionInput = () => this.schedulePrepare()

    this.el.addEventListener("click", this._onClick)
    document.getElementById("y-pos-input")?.addEventListener("input", this._onPositionInput)

    // Pre-render immediately so mobile taps can call navigator.share() synchronously
    // inside the user gesture without losing transient user activation.
    this.schedulePrepare(0)
  },

  updated() {
    this.schedulePrepare(50)
  },

  destroyed() {
    this.el.removeEventListener("click", this._onClick)
    document.getElementById("y-pos-input")?.removeEventListener("input", this._onPositionInput)
    clearTimeout(this._resetTimer)
    clearTimeout(this._prepareTimer)
    if (this._previewObjectUrl) URL.revokeObjectURL(this._previewObjectUrl)
  },

  openPreviewModal(prepared, copied) {
    const body = document.getElementById("share-position-body")
    if (!body) return

    if (this._previewObjectUrl) URL.revokeObjectURL(this._previewObjectUrl)
    this._previewObjectUrl = URL.createObjectURL(prepared.blob)

    const previewImg = body.querySelector("[data-share-preview]")
    const hintEl = body.querySelector("[data-share-hint]")
    const downloadLink = body.querySelector("[data-share-download]")

    if (previewImg) previewImg.src = this._previewObjectUrl
    if (downloadLink) {
      downloadLink.href = this._previewObjectUrl
      downloadLink.download = prepared.filename
    }
    if (hintEl) {
      hintEl.textContent = copied
        ? this.el.dataset.hintCopied || "Copied to clipboard! Paste it directly, or download below."
        : this.el.dataset.hintFallback || "Long-press or right-click the image to share/copy, or download below."
    }

    this.js().exec(this.el.dataset.showModal)
  },

  setLabel(text) {
    const labelEl = this.el.querySelector("[data-share-label]")
    if (labelEl) labelEl.textContent = text
  },

  scheduleReset() {
    clearTimeout(this._resetTimer)
    this._resetTimer = setTimeout(() => {
      this.setLabel(this.el.dataset.labelDefault || "Share Position")
    }, 2500)
  },

  getPositionData() {
    const xInput = document.getElementById("x-pos-input")
    const yInput = document.getElementById("y-pos-input")
    const canteenInput = document.getElementById("canteen-input")

    const rawX = xInput?.value !== "" ? xInput?.value : this.el.dataset.x
    const rawY = yInput?.value !== "" ? yInput?.value : this.el.dataset.y
    const canteenId = canteenInput?.value || this.el.dataset.canteen || ""

    let canteens = {}
    try {
      canteens = JSON.parse(this.el.dataset.canteens || "{}")
    } catch {}

    const canteen = canteens[canteenId] || Object.values(canteens)[0]
    const canteenLabel = canteen
      ? canteen.floor
        ? `${canteen.short_name || canteen.name} (${canteen.floor})`
        : canteen.short_name || canteen.name
      : "Mensaplan"

    return {
      x: Number.isFinite(parseFloat(rawX)) ? parseFloat(rawX) : 0,
      y: Number.isFinite(parseFloat(rawY)) ? parseFloat(rawY) : 0,
      canteenId: canteen ? canteen.id : canteenId || "plan",
      canteenLabel,
      imageTagline: this.el.dataset.imageTagline || "",
      shareText: this.el.dataset.shareText || "",
      planUrl: canteen ? canteen.image : "",
      avatarUrl: this.el.dataset.avatarUrl || "",
      userName: this.el.dataset.userName || "",
    }
  },

  makeKey(data) {
    return `${data.canteenId}|${data.x}|${data.y}|${data.avatarUrl}|${data.imageTagline}`
  },

  schedulePrepare(delayMs = 50) {
    clearTimeout(this._prepareTimer)
    this._prepareTimer = setTimeout(() => {
      this.prepareImage().catch(() => {})
    }, delayMs)
  },

  prepareImage(data = this.getPositionData()) {
    const key = this.makeKey(data)
    if (this._prepared?.key === key) return Promise.resolve(this._prepared)
    if (this._prepareInFlight?.key === key) return this._prepareInFlight.promise
    if (!data.planUrl) return Promise.reject(new Error("Missing floor plan URL"))

    const promise = renderPositionImage(data)
      .then((blob) => {
        const filename = `mensaplan-${data.canteenId}.png`
        const result = { key, blob, file: new File([blob], filename, { type: "image/png" }), filename }
        this._prepared = result
        return result
      })
      .finally(() => {
        if (this._prepareInFlight?.key === key) this._prepareInFlight = null
      })

    this._prepareInFlight = { key, promise }
    return promise
  },

  async handleShare() {
    if (this._busy) return
    this._busy = true

    try {
      const data = this.getPositionData()
      const key = this.makeKey(data)
      let prepared = this._prepared?.key === key ? this._prepared : null

      if (!prepared) {
        this.el.disabled = true
        this.setLabel(this.el.dataset.labelPreparing || "Preparing image...")
        prepared = await this.prepareImage(data)
      }

      const shareResult = await tryNativeShare(prepared.file, data)
      if (shareResult === "shared" || shareResult === "aborted") {
        this.setLabel(this.el.dataset.labelDefault || "Share Position")
        return
      }

      const copied = await tryCopyToClipboard(prepared.blob)
      this.setLabel(this.el.dataset.labelDefault || "Share Position")
      this.openPreviewModal(prepared, copied)
    } catch (err) {
      console.error("Failed to share position image:", err)
      this.setLabel(this.el.dataset.labelError || "Could not export image")
      this.scheduleReset()
    } finally {
      this._busy = false
      this.el.disabled = false
    }
  },
}
