const PLAN_WIDTH = 1200
const PADDING = 28
const HEADER_HEIGHT = 56
const AVATAR_TIMEOUT_MS = 1500

const planImageCache = new Map()
const avatarImageCache = new Map()

function loadImage(src, { crossOrigin = null, timeoutMs = 5000 } = {}) {
  return new Promise((resolve, reject) => {
    const img = new Image()
    if (crossOrigin) {
      img.crossOrigin = crossOrigin
    }

    let settled = false
    const timer = setTimeout(() => {
      if (!settled) {
        settled = true
        reject(new Error("Image load timeout"))
      }
    }, timeoutMs)

    img.onload = () => {
      if (!settled) {
        settled = true
        clearTimeout(timer)
        resolve(img)
      }
    }

    img.onerror = (err) => {
      if (!settled) {
        settled = true
        clearTimeout(timer)
        reject(err)
      }
    }

    img.src = src
  })
}

async function loadPlanImage(planUrl, targetWidth) {
  const cacheKey = `${planUrl}@${targetWidth}`
  if (planImageCache.has(cacheKey)) {
    return planImageCache.get(cacheKey)
  }

  const promise = (async () => {
    const cleanUrl = planUrl.split("?")[0].toLowerCase()

    if (cleanUrl.endsWith(".svg")) {
      const response = await fetch(planUrl)
      if (!response.ok) {
        throw new Error(`Failed to fetch plan SVG: ${response.status}`)
      }
      const svgText = await response.text()
      const parser = new DOMParser()
      const doc = parser.parseFromString(svgText, "image/svg+xml")
      const svgEl = doc.documentElement

      let aspectRatio = 1
      const viewBox = svgEl.getAttribute("viewBox")
      if (viewBox) {
        const parts = viewBox.trim().split(/[\s,]+/).map(Number)
        if (parts.length === 4 && parts[2] > 0 && parts[3] > 0) {
          aspectRatio = parts[3] / parts[2]
        }
      }

      const targetHeight = Math.round(targetWidth * aspectRatio)
      svgEl.setAttribute("width", String(targetWidth))
      svgEl.setAttribute("height", String(targetHeight))

      const serialized = new XMLSerializer().serializeToString(svgEl)
      const blob = new Blob([serialized], { type: "image/svg+xml;charset=utf-8" })
      const objectUrl = URL.createObjectURL(blob)

      try {
        const img = await loadImage(objectUrl)
        return { img, width: targetWidth, height: targetHeight }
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
  if (avatarImageCache.has(avatarUrl)) {
    return avatarImageCache.get(avatarUrl)
  }

  const promise = loadImage(avatarUrl, {
    crossOrigin: "anonymous",
    timeoutMs: AVATAR_TIMEOUT_MS,
  }).catch(() => null)

  avatarImageCache.set(avatarUrl, promise)
  return promise
}

function drawRoundedRect(ctx, x, y, width, height, radius) {
  ctx.beginPath()
  ctx.moveTo(x + radius, y)
  ctx.lineTo(x + width - radius, y)
  ctx.quadraticCurveTo(x + width, y, x + width, y + radius)
  ctx.lineTo(x + width, y + height - radius)
  ctx.quadraticCurveTo(x + width, y + height, x + width - radius, y + height)
  ctx.lineTo(x + radius, y + height)
  ctx.quadraticCurveTo(x, y + height, x, y + height - radius)
  ctx.lineTo(x, y + radius)
  ctx.quadraticCurveTo(x, y, x + radius, y)
  ctx.closePath()
}

function drawUserMarker(ctx, cx, cy, radius, avatarImg, userName) {
  // Subtle drop shadow + white outer halo for visibility over floor plan lines
  ctx.save()
  ctx.shadowColor = "rgba(0, 0, 0, 0.3)"
  ctx.shadowBlur = 14
  ctx.shadowOffsetY = 4
  ctx.beginPath()
  ctx.arc(cx, cy, radius + 7, 0, Math.PI * 2)
  ctx.fillStyle = "#ffffff"
  ctx.fill()
  ctx.restore()

  // Blue ring matching the UI's ring-blue-600
  ctx.save()
  ctx.beginPath()
  ctx.arc(cx, cy, radius + 4, 0, Math.PI * 2)
  ctx.fillStyle = "#2563eb"
  ctx.fill()
  ctx.restore()

  // Circular clip for avatar or fallback initial
  ctx.save()
  ctx.beginPath()
  ctx.arc(cx, cy, radius, 0, Math.PI * 2)
  ctx.clip()

  if (avatarImg && avatarImg.naturalWidth > 0 && avatarImg.naturalHeight > 0) {
    // Center-crop (object-cover)
    const scale = Math.max(
      (radius * 2) / avatarImg.naturalWidth,
      (radius * 2) / avatarImg.naturalHeight
    )
    const drawW = avatarImg.naturalWidth * scale
    const drawH = avatarImg.naturalHeight * scale
    ctx.drawImage(avatarImg, cx - drawW / 2, cy - drawH / 2, drawW, drawH)
  } else {
    ctx.fillStyle = "#2563eb"
    ctx.fillRect(cx - radius, cy - radius, radius * 2, radius * 2)
    const initial = (userName || "").trim().charAt(0).toUpperCase() || "●"
    ctx.fillStyle = "#ffffff"
    ctx.font = `700 ${Math.round(radius * 0.95)}px system-ui, -apple-system, sans-serif`
    ctx.textAlign = "center"
    ctx.textBaseline = "middle"
    ctx.fillText(initial, cx, cy + 1)
  }

  ctx.restore()
}

async function renderPositionImage({
  planUrl,
  canteenLabel,
  imageTagline,
  x,
  y,
  avatarUrl,
  userName,
}) {
  const [{ img: planImg, width: planW, height: planH }, avatarImg] = await Promise.all([
    loadPlanImage(planUrl, PLAN_WIDTH),
    loadAvatarImage(avatarUrl),
  ])

  const canvas = document.createElement("canvas")
  canvas.width = planW + PADDING * 2
  canvas.height = HEADER_HEIGHT + planH + PADDING * 2

  const ctx = canvas.getContext("2d")

  // Crisp white background
  ctx.fillStyle = "#ffffff"
  ctx.fillRect(0, 0, canvas.width, canvas.height)

  // Header bar with canteen name & subtle live-position tagline
  ctx.fillStyle = "#111827"
  ctx.font = "700 28px system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif"
  ctx.textAlign = "left"
  ctx.textBaseline = "middle"
  ctx.fillText(canteenLabel, PADDING, PADDING + HEADER_HEIGHT / 2 - 4)

  ctx.fillStyle = "#6b7280"
  ctx.font = "500 20px system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif"
  ctx.textAlign = "right"
  ctx.fillText(
    imageTagline || "mensaplan",
    canvas.width - PADDING,
    PADDING + HEADER_HEIGHT / 2 - 4
  )

  const planX = PADDING
  const planY = PADDING + HEADER_HEIGHT

  // Floor plan with subtle rounded border
  ctx.save()
  drawRoundedRect(ctx, planX, planY, planW, planH, 10)
  ctx.clip()
  ctx.drawImage(planImg, planX, planY, planW, planH)
  ctx.restore()

  ctx.save()
  drawRoundedRect(ctx, planX, planY, planW, planH, 10)
  ctx.strokeStyle = "#6b7280"
  ctx.lineWidth = 3
  ctx.stroke()
  ctx.restore()

  // Current user's position marker ONLY (never other users)
  const clampedX = Math.min(100, Math.max(0, x))
  const clampedY = Math.min(100, Math.max(0, y))
  const markerX = planX + (clampedX / 100) * planW
  const markerY = planY + (clampedY / 100) * planH
  const markerRadius = Math.round(planW * 0.032)

  drawUserMarker(ctx, markerX, markerY, markerRadius, avatarImg, userName)

  return new Promise((resolve, reject) => {
    canvas.toBlob((blob) => {
      if (blob) {
        resolve(blob)
      } else {
        reject(new Error("Canvas toBlob returned null"))
      }
    }, "image/png")
  })
}

function buildNativeSharePayload(file, data) {
  if (typeof navigator.share !== "function") {
    return null
  }

  const candidates = []
  if (data.shareText) {
    candidates.push({ files: [file], title: data.canteenLabel, text: data.shareText })
  }
  candidates.push({ files: [file], title: data.canteenLabel })
  candidates.push({ files: [file] })

  if (typeof navigator.canShare === "function") {
    for (const candidate of candidates) {
      try {
        if (navigator.canShare(candidate)) {
          return candidate
        }
      } catch (_) {
        // Ignore and try simpler payload
      }
    }
    return null
  }

  return candidates[0]
}

async function tryNativeShare(file, data) {
  const payload = buildNativeSharePayload(file, data)
  if (!payload) {
    return "unsupported"
  }

  try {
    await navigator.share(payload)
    return "shared"
  } catch (err) {
    if (err && err.name === "AbortError") {
      return "aborted"
    }

    // If sharing files + text failed on a browser quirk, retry with files-only
    if (payload.text || payload.title) {
      const filesOnly = { files: [file] }
      const canShareFilesOnly =
        typeof navigator.canShare !== "function" ||
        (() => {
          try {
            return navigator.canShare(filesOnly)
          } catch (_) {
            return false
          }
        })()

      if (canShareFilesOnly) {
        try {
          await navigator.share(filesOnly)
          return "shared"
        } catch (retryErr) {
          if (retryErr && retryErr.name === "AbortError") {
            return "aborted"
          }
        }
      }
    }

    return "failed"
  }
}

function triggerDownload(blob, filename) {
  const url = URL.createObjectURL(blob)
  const link = document.createElement("a")
  link.href = url
  link.download = filename
  document.body.appendChild(link)
  link.click()
  document.body.removeChild(link)
  setTimeout(() => URL.revokeObjectURL(url), 5000)
}

async function tryCopyToClipboard(blob) {
  if (
    navigator.clipboard &&
    typeof navigator.clipboard.write === "function" &&
    typeof ClipboardItem !== "undefined"
  ) {
    try {
      await navigator.clipboard.write([new ClipboardItem({ "image/png": blob })])
      return true
    } catch (_) {
      return false
    }
  }
  return false
}

export const SharePosition = {
  mounted() {
    this._resetTimer = null
    this._prepareTimer = null
    this._closeTimer = null
    this._busy = false
    this._prepared = null
    this._prepareInFlight = null
    this._previewObjectUrl = null
    this._activePreview = null

    this._onClick = () => this.handleShare()
    this._onPositionInput = () => this.schedulePrepare()
    this._onKeydown = (event) => {
      if (event.key === "Escape") {
        this.closePreviewModal()
      }
    }
    this._onModalBackdropClick = (event) => {
      if (event.target === this._modalEl) {
        this.closePreviewModal()
      }
    }
    this._onModalCloseClick = () => this.closePreviewModal()
    this._onModalDownloadClick = () => {
      if (this._activePreview) {
        triggerDownload(this._activePreview.blob, this._activePreview.filename)
      }
    }

    this.el.addEventListener("click", this._onClick)
    const yInput = document.getElementById("y-pos-input")
    if (yInput) {
      yInput.addEventListener("input", this._onPositionInput)
    }

    this._modalEl = document.getElementById("share-position-modal")
    if (this._modalEl) {
      this._modalEl.addEventListener("click", this._onModalBackdropClick)
      const closeBtn = this._modalEl.querySelector("[data-share-close]")
      const downloadBtn = this._modalEl.querySelector("[data-share-download]")
      if (closeBtn) closeBtn.addEventListener("click", this._onModalCloseClick)
      if (downloadBtn) downloadBtn.addEventListener("click", this._onModalDownloadClick)
    }

    // Pre-render immediately so mobile taps can call navigator.share() synchronously
    // inside the user gesture without losing transient user activation.
    this.schedulePrepare(0)
  },

  updated() {
    this.schedulePrepare(50)
  },

  destroyed() {
    this.closePreviewModal()
    this.el.removeEventListener("click", this._onClick)
    const yInput = document.getElementById("y-pos-input")
    if (yInput) {
      yInput.removeEventListener("input", this._onPositionInput)
    }
    if (this._modalEl) {
      this._modalEl.removeEventListener("click", this._onModalBackdropClick)
      const closeBtn = this._modalEl.querySelector("[data-share-close]")
      const downloadBtn = this._modalEl.querySelector("[data-share-download]")
      if (closeBtn) closeBtn.removeEventListener("click", this._onModalCloseClick)
      if (downloadBtn) downloadBtn.removeEventListener("click", this._onModalDownloadClick)
    }
    if (this._resetTimer) {
      clearTimeout(this._resetTimer)
    }
    if (this._prepareTimer) {
      clearTimeout(this._prepareTimer)
    }
    if (this._closeTimer) {
      clearTimeout(this._closeTimer)
    }
  },

  openPreviewModal(prepared, copied) {
    if (!this._modalEl) {
      triggerDownload(prepared.blob, prepared.filename)
      return
    }

    if (this._previewObjectUrl) {
      URL.revokeObjectURL(this._previewObjectUrl)
    }
    this._previewObjectUrl = URL.createObjectURL(prepared.blob)
    this._activePreview = prepared

    const previewImg = this._modalEl.querySelector("[data-share-preview]")
    const hintEl = this._modalEl.querySelector("[data-share-hint]")

    if (previewImg) {
      previewImg.src = this._previewObjectUrl
    }
    if (hintEl) {
      hintEl.textContent = copied
        ? this.el.dataset.hintCopied ||
          "Copied to clipboard! Paste it directly, or download below."
        : this.el.dataset.hintFallback ||
          "Long-press or right-click the image to share/copy, or download below."
    }

    if (this._closeTimer) {
      clearTimeout(this._closeTimer)
      this._closeTimer = null
    }
    this._modalEl.classList.remove("hidden")
    this._modalEl.classList.add("flex")
    const panelEl = this._modalEl.querySelector("[data-share-panel]")
    requestAnimationFrame(() => {
      if (!this._modalEl) return
      this._modalEl.classList.remove("opacity-0")
      this._modalEl.classList.add("opacity-100")
      if (panelEl) {
        panelEl.classList.remove("opacity-0", "scale-95")
        panelEl.classList.add("opacity-100", "scale-100")
      }
    })
    window.addEventListener("keydown", this._onKeydown)
  },

  closePreviewModal() {
    if (this._closeTimer) {
      clearTimeout(this._closeTimer)
      this._closeTimer = null
    }
    if (this._modalEl) {
      const modalEl = this._modalEl
      const panelEl = modalEl.querySelector("[data-share-panel]")
      modalEl.classList.remove("opacity-100")
      modalEl.classList.add("opacity-0")
      if (panelEl) {
        panelEl.classList.remove("opacity-100", "scale-100")
        panelEl.classList.add("opacity-0", "scale-95")
      }
      this._closeTimer = setTimeout(() => {
        modalEl.classList.add("hidden")
        modalEl.classList.remove("flex")
        const previewImg = modalEl.querySelector("[data-share-preview]")
        if (previewImg) {
          previewImg.removeAttribute("src")
        }
      }, 220)
    }
    if (this._previewObjectUrl) {
      URL.revokeObjectURL(this._previewObjectUrl)
      this._previewObjectUrl = null
    }
    this._activePreview = null
    window.removeEventListener("keydown", this._onKeydown)
  },

  setLabel(text) {
    const labelEl = this.el.querySelector("[data-share-label]")
    if (labelEl) {
      labelEl.textContent = text
    }
  },

  scheduleReset() {
    if (this._resetTimer) {
      clearTimeout(this._resetTimer)
    }
    this._resetTimer = setTimeout(() => {
      this.setLabel(this.el.dataset.labelDefault || "Share Position")
    }, 2500)
  },

  getPositionData() {
    const xInput = document.getElementById("x-pos-input")
    const yInput = document.getElementById("y-pos-input")
    const canteenInput = document.getElementById("canteen-input")

    const rawX = xInput && xInput.value !== "" ? xInput.value : this.el.dataset.x
    const rawY = yInput && yInput.value !== "" ? yInput.value : this.el.dataset.y
    const canteenId =
      (canteenInput && canteenInput.value) || this.el.dataset.canteen || ""

    let canteens = {}
    try {
      canteens = JSON.parse(this.el.dataset.canteens || "{}")
    } catch (_) {
      canteens = {}
    }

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
    if (this._prepareTimer) {
      clearTimeout(this._prepareTimer)
    }
    if (this._closeTimer) {
      clearTimeout(this._closeTimer)
    }
    this._prepareTimer = setTimeout(() => {
      this.prepareImage().catch(() => {
        // Ignore background pre-render failures; click handler will retry and surface errors
      })
    }, delayMs)
  },

  prepareImage(data = this.getPositionData()) {
    const key = this.makeKey(data)
    if (this._prepared && this._prepared.key === key) {
      return Promise.resolve(this._prepared)
    }
    if (this._prepareInFlight && this._prepareInFlight.key === key) {
      return this._prepareInFlight.promise
    }
    if (!data.planUrl) {
      return Promise.reject(new Error("Missing floor plan URL"))
    }

    const promise = renderPositionImage(data)
      .then((blob) => {
        const filename = `mensaplan-${data.canteenId}.png`
        const file = new File([blob], filename, { type: "image/png" })
        const result = { key, blob, file, filename }
        this._prepared = result
        return result
      })
      .finally(() => {
        if (this._prepareInFlight && this._prepareInFlight.key === key) {
          this._prepareInFlight = null
        }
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

      // Fast path: if the PNG is already pre-rendered, invoke navigator.share()
      // synchronously inside the click gesture before any awaits or DOM mutations!
      let prepared = this._prepared && this._prepared.key === key ? this._prepared : null

      if (!prepared) {
        this.el.disabled = true
        this.setLabel(this.el.dataset.labelPreparing || "Preparing image...")
        prepared = await this.prepareImage(data)
      }

      // 1. Always attempt native Web Share API first (mobile iOS/Android, macOS Safari)
      const shareResult = await tryNativeShare(prepared.file, data)
      if (shareResult === "shared" || shareResult === "aborted") {
        this.setLabel(this.el.dataset.labelDefault || "Share Position")
        return
      }

      // 2. Fallback when native file sharing isn't available (Mobile Firefox, PC):
      //    copy to clipboard (best-effort) + open preview modal for long-press share or download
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
