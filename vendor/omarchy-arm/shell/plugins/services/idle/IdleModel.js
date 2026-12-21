function secondsFromConfig(value, fallback) {
  var n = Number(value)
  if (!isFinite(n) || n < 0) return fallback
  return Math.floor(n)
}

// A timeout of "never" (or false) turns that step off.
function isNever(value) {
  return value === false || String(value).trim().toLowerCase() === "never"
}

// Seconds after which the first enabled step runs, or -1 when every step is off.
function firstTimeout(timeouts) {
  var first = -1
  for (var i = 0; i < timeouts.length; i++) {
    var t = timeouts[i]
    if (t >= 0 && (first < 0 || t < first)) first = t
  }
  return first
}

function eventParts(event, count) {
  try {
    if (event && event.parse) return event.parse(count)
  } catch (error) {
  }
  return String(event && event.data ? event.data : "").split(",")
}

function screensaverWindowsAfter(windows, address, visible) {
  var key = String(address || "")
  if (!key) {
    var current = windows || {}
    var existingCount = 0
    for (var currentKey in current) {
      if (current[currentKey]) existingCount++
    }
    return { windows: current, count: existingCount }
  }

  var next = {}
  var count = 0
  for (var existing in windows || {}) {
    if (existing !== key && windows[existing]) {
      next[existing] = true
      count++
    }
  }

  if (visible) {
    next[key] = true
    count++
  }

  return {
    windows: next,
    count: count
  }
}

if (typeof module !== "undefined") {
  module.exports = {
    secondsFromConfig: secondsFromConfig,
    isNever: isNever,
    firstTimeout: firstTimeout,
    eventParts: eventParts,
    screensaverWindowsAfter: screensaverWindowsAfter
  }
}
