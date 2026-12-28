(function () {
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('/web/sw.js').catch(() => {});
  }

  let ws = null;
  let token = null;
  let watchId = null;
  let currentAlertId = null;
  let currentEmgId = null;

  const phrases = {
    en: {
      NO_ALERT: 'No active advisory',
      GENERAL_WARNING: 'Emergency vehicle approaching. Give way when safe.',
      STAY_IN_LANE: 'Emergency passing adjacent. Hold lane when safe.',
      MOVE_LEFT_WHEN_SAFE: 'Emergency approaching. Move left when safe.',
      MOVE_RIGHT_WHEN_SAFE: 'Emergency approaching. Move right when safe.',
      SLOW_DOWN_AND_KEEP_CLEAR: 'Emergency very close. Slow down & keep clear.',
    },
    te: {
      NO_ALERT: 'ప్రస్తుతం అత్యవసర హెచ్చరిక లేదు',
      GENERAL_WARNING: 'అత్యవసర వాహనం వస్తోంది. సురక్షితంగా ఉన్నప్పుడు దారి ఇవ్వండి.',
      STAY_IN_LANE: 'పక్క లేన్ ద్వారా అత్యవసర వాహనం వెళుతోంది. మీ లేన్‌లో ఉండండి.',
      MOVE_LEFT_WHEN_SAFE: 'అత్యవసర వాహనం వస్తోంది. సురక్షితమైతే ఎడమవైపుకు వెళ్ళండి.',
      MOVE_RIGHT_WHEN_SAFE: 'అత్యవసర వాహనం వస్తోంది. సురక్షితమైతే కుడివైపుకు వెళ్ళండి.',
      SLOW_DOWN_AND_KEEP_CLEAR: 'అత్యవసర వాహనం చాలా దగ్గరలో ఉంది. వేగం తగ్గించండి.',
    },
    ta: {
      NO_ALERT: 'தற்போது அவசர எச்சரிக்கை இல்லை',
      GENERAL_WARNING: 'அவசர வாகனம் வருகிறது. பாதுகாப்பாக வழி விடவும்.',
      STAY_IN_LANE: 'அவசர வாகனம் அருகில் செல்கிறது. உங்கள் பாதையில் இருங்கள்.',
      MOVE_LEFT_WHEN_SAFE: 'அவசர வாகனம் வருகிறது. பாதுகாப்பானால் இடதுபுறம் செல்லவும்.',
      MOVE_RIGHT_WHEN_SAFE: 'அவசர வாகனம் வருகிறது. பாதுகாப்பானால் வலதுபுறம் செல்லவும்.',
      SLOW_DOWN_AND_KEEP_CLEAR: 'அவசர வாகனம் மிக அருகில் உள்ளது. வேகத்தைக் குறைக்கவும்.',
    },
  };

  async function api(path, body, method = 'POST') {
    const headers = { 'Content-Type': 'application/json' };
    if (token) headers['Authorization'] = 'Bearer ' + token;
    const r = await fetch(path, { method, headers, body: body ? JSON.stringify(body) : undefined });
    return r.json();
  }

  function renderAdvisory(action, emgId, dist, eta) {
    const lang = document.getElementById('langSelect').value;
    const card = document.getElementById('advisoryCard');
    const headline = (phrases[lang] || phrases.en)[action] || phrases.en.GENERAL_WARNING;
    document.getElementById('advHeadline').textContent = headline;
    document.getElementById('emgLabel').textContent = emgId || 'MONITORING';
    document.getElementById('freshLabel').textContent = 'LIVE SYNC';

    if (action === 'NO_ALERT') {
      card.className = 'card advisory adv-clear';
      document.getElementById('advMeta').textContent = 'Advisory only · Monitoring corridor.';
      document.getElementById('ackBox').style.display = 'none';
    } else if (action === 'STAY_IN_LANE' || action === 'GENERAL_WARNING') {
      card.className = 'card advisory adv-warn';
      document.getElementById('advMeta').textContent = `Approx ${Math.round(dist || 0)} m · ETA ${Math.round(eta || 0)} s`;
      document.getElementById('ackBox').style.display = 'block';
    } else {
      card.className = 'card advisory adv-crit';
      document.getElementById('advMeta').textContent = `Approx ${Math.round(dist || 0)} m · ETA ${Math.round(eta || 0)} s`;
      document.getElementById('ackBox').style.display = 'block';
    }
  }

  function connectWs(vid) {
    if (ws) ws.close();
    const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
    const q = token ? ('?token=' + encodeURIComponent(token)) : '';
    ws = new WebSocket(`${proto}//${location.host}/ws/driver/${vid}${q}`);
    ws.onopen = () => { document.getElementById('wsBadge').textContent = 'CONNECTED'; };
    ws.onclose = () => {
      document.getElementById('wsBadge').textContent = 'OFFLINE';
      document.getElementById('freshLabel').textContent = 'Connection unavailable';
    };
    ws.onmessage = (ev) => {
      const msg = JSON.parse(ev.data);
      const p = msg.payload || {};
      if (msg.event === 'TARGETED_ALERT' || msg.event === 'DRIVER_TELEMETRY_UPDATE') {
        currentAlertId = p.alert_id || currentAlertId;
        currentEmgId = msg.emergency_id;
        renderAdvisory(p.action, msg.emergency_id, p.distance_m, p.eta_seconds);
      } else if (msg.event === 'CORRIDOR_CLEARED' || msg.event === 'MISSION_STOPPED') {
        currentAlertId = null;
        renderAdvisory('NO_ALERT', null, 0, 0);
        document.getElementById('advHeadline').textContent = 'Emergency advisory ended';
      }
    };
  }

  document.getElementById('startBtn').addEventListener('click', async () => {
    const vid = document.getElementById('vehIdInput').value.trim().toUpperCase();
    if (!vid) return;
    const sess = await api('/api/auth/session', { subject_id: vid, role: 'driver' });
    token = sess.access_token;

    let lat = 12.9716, lon = 77.5958;
    if ('geolocation' in navigator) {
      navigator.geolocation.getCurrentPosition(
        async (pos) => {
          lat = pos.coords.latitude;
          lon = pos.coords.longitude;
          await api('/api/vehicles/register', {
            vehicle_id: vid, latitude: lat, longitude: lon,
            heading: pos.coords.heading || 0, speed_kmh: (pos.coords.speed || 0) * 3.6,
            gps_accuracy_m: pos.coords.accuracy, location_sharing: true,
          });
        },
        async () => {
          await api('/api/vehicles/register', {
            vehicle_id: vid, latitude: lat, longitude: lon, heading: 90, speed_kmh: 0, location_sharing: true,
          });
        }
      );
      watchId = navigator.geolocation.watchPosition((pos) => {
        api(`/api/vehicles/${vid}/location`, {
          latitude: pos.coords.latitude, longitude: pos.coords.longitude,
          heading: pos.coords.heading || 0, speed_kmh: (pos.coords.speed || 0) * 3.6,
          gps_accuracy_m: pos.coords.accuracy, location_sharing: true,
        }).catch(() => {});
      });
    } else {
      await api('/api/vehicles/register', {
        vehicle_id: vid, latitude: lat, longitude: lon, heading: 90, speed_kmh: 0, location_sharing: true,
      });
    }
    connectWs(vid);
    renderAdvisory('NO_ALERT', null, 0, 0);
  });

  document.getElementById('ackBtn').addEventListener('click', async () => {
    const vid = document.getElementById('vehIdInput').value.trim().toUpperCase();
    await api(`/api/alerts/${vid}/acknowledge`, { alert_id: currentAlertId, emergency_id: currentEmgId });
    document.getElementById('ackBtn').textContent = 'ADVISORY ACKNOWLEDGED';
  });

  document.getElementById('notifBtn').addEventListener('click', async () => {
    if ('Notification' in window) {
      await Notification.requestPermission();
    }
  });

  document.getElementById('withdrawBtn').addEventListener('click', async () => {
    const vid = document.getElementById('vehIdInput').value.trim().toUpperCase();
    if (watchId !== null && 'geolocation' in navigator) navigator.geolocation.clearWatch(watchId);
    if (ws) ws.close();
    await api(`/api/vehicles/${vid}/consent`, { location_sharing: false, withdraw_completely: true });
    document.getElementById('advHeadline').textContent = 'Consent withdrawn — tracking stopped';
    document.getElementById('ackBox').style.display = 'none';
  });
})();
