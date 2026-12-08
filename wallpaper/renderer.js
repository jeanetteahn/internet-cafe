// ---- Weather codes ----------------------------------------------------------
// WMO codes from Open-Meteo (text table kept for overlay display only;
// bucketing below uses code ranges, not this table, to handle unlisted codes).
const WEATHER_CODES = {
  0: 'Clear sky', 1: 'Mostly clear', 2: 'Partly cloudy', 3: 'Overcast',
  45: 'Fog', 48: 'Depositing rime fog',
  51: 'Light drizzle', 53: 'Drizzle', 55: 'Dense drizzle',
  56: 'Light freezing drizzle', 57: 'Freezing drizzle',
  61: 'Light rain', 63: 'Rain', 65: 'Heavy rain',
  66: 'Light freezing rain', 67: 'Freezing rain',
  71: 'Light snow', 73: 'Snow', 75: 'Heavy snow', 77: 'Snow grains',
  80: 'Light showers', 81: 'Showers', 82: 'Violent showers',
  85: 'Light snow showers', 86: 'Snow showers',
  95: 'Thunderstorm', 96: 'Thunderstorm w/ hail', 99: 'Thunderstorm w/ heavy hail',
};

// ---- Pure bucketing functions (no DOM access) --------------------------------

/**
 * Map a WMO weather code to one of: 'sunny' | 'cloudy' | 'rain' | 'snow'.
 * Unknown codes fall back to 'cloudy'.
 */
function bucketWeatherCode(code) {
  if (code === 0 || code === 1 || code === 2) return 'sunny';
  if (code === 3 || code === 45 || code === 48) return 'cloudy';
  if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82) || (code >= 95 && code <= 99)) return 'rain';
  if ((code >= 71 && code <= 77) || code === 85 || code === 86) return 'snow';
  return 'cloudy';
}

/**
 * If the sky bucket is 'sunny' but it's night, degrade to 'cloudy'.
 * Isolated so a dedicated night video can replace this rule later.
 */
function applyNightRule(bucket, isDay) {
  if (bucket === 'sunny' && isDay === 0) return 'cloudy';
  return bucket;
}

/**
 * Derive the displayed condition from a raw weather response.
 * Returns one of: 'sunny' | 'cloudy' | 'rain' | 'snow'.
 */
function weatherToCondition(weatherCode, isDay) {
  return applyNightRule(bucketWeatherCode(weatherCode), isDay);
}

// ---- Video paths ------------------------------------------------------------
const VIDEO_PATHS = {
  sunny:  'assets/weather/sunny.mp4',
  cloudy: 'assets/weather/cloudy.mp4',
  rain:   'assets/weather/rain.mp4',
  snow:   'assets/weather/snow.mp4',
};

// ---- Query-parameter overrides (from main.js via loadFile) ------------------
const _params = new URLSearchParams(location.search);

const FORCE_WEATHER = (() => {
  const v = _params.get('WALLPAPER_FORCE_WEATHER');
  if (v && VIDEO_PATHS[v]) return v;
  if (v) console.log(`[weather-bg] ignoring invalid WALLPAPER_FORCE_WEATHER="${v}"`);
  return null;
})();

const FORCE_LOCATION = (() => {
  const v = _params.get('WALLPAPER_LOCATION');
  if (!v) return null;
  const parts = v.split('|');
  const lat = parseFloat(parts[0]);
  const lon = parseFloat(parts[1]);
  if (parts.length === 2 && isFinite(lat) && isFinite(lon)) return { lat, lon };
  console.log(`[weather-bg] ignoring invalid WALLPAPER_LOCATION="${v}" — expected "lat|lon"`);
  return null;
})();

// ---- localStorage helpers ---------------------------------------------------
const LS_KEY = 'weather-bg-condition';

function lsLoad() {
  try { return localStorage.getItem(LS_KEY) || null; } catch (_) { return null; }
}

function lsSave(condition) {
  try { localStorage.setItem(LS_KEY, condition); } catch (_) {}
}

// ---- Video layer state ------------------------------------------------------
// Two <video> elements crossfade; only one is "active" (opacity 1) at a time.
const layers = [
  document.getElementById('bg-a'),
  document.getElementById('bg-b'),
];
let activeIdx = 0;        // which layer is currently visible
let currentCondition = null;
let swapInProgress = false;

const SWAP_TIMEOUT_MS = 10000;

function activeLayer()   { return layers[activeIdx]; }
function inactiveLayer() { return layers[activeIdx ^ 1]; }

/**
 * Immediately show a condition with no crossfade — used for the very first
 * frame so the screen is never black.
 */
function showInitial(condition) {
  const layer = activeLayer();
  layer.src = VIDEO_PATHS[condition];
  layer.load();
  layer.play().catch(() => {});
  layer.classList.add('active');
  currentCondition = condition;
  lsSave(condition);
  console.log(`[weather-bg] initial show condition=${condition}`);
}

/**
 * Crossfade to a new condition.
 * - Sets src on the inactive layer, waits for canplay, plays, fades in.
 * - After the CSS transition ends, releases the old layer.
 * - Aborts with a log if canplay doesn't fire within SWAP_TIMEOUT_MS.
 */
function swapTo(condition) {
  if (condition === currentCondition) return;
  if (swapInProgress) return;

  swapInProgress = true;
  const incoming = inactiveLayer();
  const outgoing = activeLayer();

  let timer = null;

  function abort(reason) {
    clearTimeout(timer);
    incoming.removeEventListener('canplay', onCanPlay);
    incoming.removeEventListener('error', onError);
    incoming.pause();
    incoming.removeAttribute('src');
    incoming.load();
    swapInProgress = false;
    console.log(`[weather-bg] swap aborted (${reason}) — keeping condition=${currentCondition}`);
  }

  function onCanPlay() {
    clearTimeout(timer);
    incoming.removeEventListener('canplay', onCanPlay);
    incoming.removeEventListener('error', onError);

    // Only crossfade after play() actually starts — if it rejects, abort
    // before modifying any visual state so the outgoing layer stays active.
    incoming.play().then(() => {
      incoming.classList.add('active');
      outgoing.classList.remove('active');

      outgoing.addEventListener('transitionend', function cleanup() {
        outgoing.removeEventListener('transitionend', cleanup);
        outgoing.pause();
        outgoing.removeAttribute('src');
        outgoing.load();
      }, { once: true });

      activeIdx ^= 1;
      currentCondition = condition;
      lsSave(condition);
      swapInProgress = false;
      console.log(`[weather-bg] swap complete condition=${condition}`);
    }).catch((e) => {
      abort(`play() rejected: ${e.message}`);
    });
  }

  function onError() {
    abort(`video error on ${condition}`);
  }

  timer = setTimeout(() => abort('canplay timeout'), SWAP_TIMEOUT_MS);
  incoming.addEventListener('canplay', onCanPlay, { once: true });
  incoming.addEventListener('error', onError, { once: true });

  incoming.src = VIDEO_PATHS[condition];
  incoming.load();
}

// ---- Anti-flapping state ----------------------------------------------------
let pendingCondition = null;   // candidate seen on the previous poll
let confirmedOnce = false;     // true after first successful fetch

// ---- Location cache (memory only, refresh every 6 hours) --------------------
let _cachedLocation = null;
let _locationFetchedAt = 0;
const LOCATION_CACHE_MS = 6 * 60 * 60 * 1000;

async function getLocation() {
  const now = Date.now();
  if (_cachedLocation && (now - _locationFetchedAt) < LOCATION_CACHE_MS) {
    return _cachedLocation;
  }

  if (FORCE_LOCATION) {
    _cachedLocation = FORCE_LOCATION;
    _locationFetchedAt = now;
    console.log(`[weather-bg] location override lat=${FORCE_LOCATION.lat} lon=${FORCE_LOCATION.lon}`);
    return _cachedLocation;
  }

  // IP-based geolocation: plain http:// — ip-api.com free tier has no HTTPS
  // (identical comment in the original renderer.js and kiosk-browsers.js).
  const res = await fetch('http://ip-api.com/json/');
  if (!res.ok) throw new Error('geolocation lookup failed');
  const data = await res.json();
  _cachedLocation = { lat: data.lat, lon: data.lon, city: data.city, region: data.regionName };
  _locationFetchedAt = now;
  console.log(`[weather-bg] location refreshed city=${data.city} lat=${data.lat} lon=${data.lon}`);
  return _cachedLocation;
}

async function getWeather(lat, lon) {
  const url = `https://api.open-meteo.com/v1/forecast?latitude=${lat}&longitude=${lon}&current=temperature_2m,weather_code,is_day&temperature_unit=fahrenheit`;
  const res = await fetch(url);
  if (!res.ok) throw new Error('weather lookup failed');
  const data = await res.json();
  return {
    tempF:       Math.round(data.current.temperature_2m),
    weatherCode: data.current.weather_code,
    isDay:       data.current.is_day,
    conditionText: WEATHER_CODES[data.current.weather_code] || 'Unknown',
  };
}

// ---- Main refresh loop ------------------------------------------------------

async function refreshWeather() {
  try {
    const loc     = await getLocation();
    const weather = await getWeather(loc.lat, loc.lon);
    const bucket  = bucketWeatherCode(weather.weatherCode);
    const condition = FORCE_WEATHER || weatherToCondition(weather.weatherCode, weather.isDay);

    console.log(
      `[weather-bg] fetch ok code=${weather.weatherCode} is_day=${weather.isDay}` +
      ` bucket=${bucket} condition=${condition}` +
      (FORCE_WEATHER ? ' (forced)' : '')
    );

    // Update overlay text (overlay stays display:none per constraint, but keep data fresh)
    document.getElementById('temp').textContent = `${weather.tempF}°`;
    document.getElementById('condition').textContent = weather.conditionText;
    document.getElementById('place').textContent = [loc.city, loc.region].filter(Boolean).join(', ');

    if (FORCE_WEATHER) {
      // Forced condition: skip anti-flapping, never change from the forced video.
      return;
    }

    if (!confirmedOnce) {
      // First successful fetch: switch immediately.
      confirmedOnce = true;
      pendingCondition = null;
      console.log(`[weather-bg] first fetch — switching to condition=${condition}`);
      swapTo(condition);
      return;
    }

    // Anti-flapping: require two consecutive polls to agree before switching.
    if (condition !== currentCondition) {
      if (pendingCondition === condition) {
        console.log(`[weather-bg] confirmed switch to condition=${condition}`);
        pendingCondition = null;
        swapTo(condition);
      } else {
        console.log(`[weather-bg] pending condition=${condition} (waiting for confirmation)`);
        pendingCondition = condition;
      }
    } else {
      pendingCondition = null;
    }

  } catch (err) {
    console.log(`[weather-bg] fetch failed — keeping current video: ${err.message}`);
  }
}

// ---- Startup ----------------------------------------------------------------

(function startup() {
  const cached   = lsLoad();
  const startCondition = FORCE_WEATHER || cached || 'cloudy';
  const source   = FORCE_WEATHER ? 'forced' : (cached ? 'cache' : 'default');
  console.log(`[weather-bg] startup condition=${startCondition} source=${source}`);
  showInitial(startCondition);

  refreshWeather();
  setInterval(refreshWeather, 15 * 60 * 1000);
})();
