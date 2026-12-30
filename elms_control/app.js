(function () {
  let apiBase = localStorage.getItem('elms_control_api_base') || '';
  let authToken = null;
  let currentRole = localStorage.getItem('elms_control_role') || 'authority';
  let mapInstance = null;
  let mapLayerGroup = null;
  let lastScenarioResult = null;
  let lastAnalyticsData = null;

  const titles = {
    overview: 'System Overview',
    live: 'Live Operations',
    emergencies: 'Active Emergencies',
    vehicles: 'Vehicles & Emergency Unit Enrollment',
    alerts: 'Alerts & Delivery Receipts',
    history: 'Incident History & Reports',
    analytics: 'Operational Analytics & Reports',
    facilities: 'Cached Emergency Facilities',
    research: 'Research Laboratory (Isolated)',
    health: 'System Health Checks',
    audit: 'Security & Operational Audit Logs',
    settings: 'Console Connection Settings',
  };

  async function apiFetch(path, opts = {}) {
    const headers = Object.assign({ 'Content-Type': 'application/json' }, opts.headers || {});
    if (authToken) headers['Authorization'] = 'Bearer ' + authToken;
    const resp = await fetch(apiBase + path, Object.assign({}, opts, { headers }));
    const data = await resp.json().catch(() => ({}));
    if (!resp.ok) throw new Error(data.detail || ('HTTP ' + resp.status));
    return data;
  }

  async function ensureAuth() {
    try {
      const res = await apiFetch('/api/auth/session', {
        method: 'POST',
        body: JSON.stringify({ subject_id: 'CONTROL_' + currentRole.toUpperCase(), role: currentRole }),
      });
      authToken = res.access_token;
      const badge = document.getElementById('authRoleBadge');
      if (badge) badge.textContent = `Session: ${currentRole} (exp ${new Date(res.expires_at * 1000).toLocaleTimeString()})`;
    } catch (_) {}
  }

  async function refreshAnalytics() {
    const rng = (document.getElementById('analyticsRange') || {}).value || 'daily';
    try {
      const data = await apiFetch(`/api/admin/analytics?range_window=${encodeURIComponent(rng)}`);
      lastAnalyticsData = data;
      const funnel = data.delivery_funnel || {};
      const dispatch = data.missions_by_dispatch || {};
      document.getElementById('analyticsSummaryBox').innerHTML = `
        <div class="kpi-grid" style="margin-bottom:12px">
          <div class="card"><div class="kpi-label">Live Missions (${data.range_window})</div><div class="kpi-value">${data.missions_total}</div></div>
          <div class="card"><div class="kpi-label">Amb / Fire / Police</div><div class="kpi-value">${dispatch.AMBULANCE || 0} / ${dispatch.FIRE || 0} / ${dispatch.POLICE || 0}</div></div>
          <div class="card"><div class="kpi-label">Dispatched / Receipt / Ack</div><div class="kpi-value">${funnel.dispatched || 0} / ${funnel.device_receipt_confirmed || 0} / ${funnel.acknowledged || 0}</div></div>
          <div class="card"><div class="kpi-label">Mean Ack RTT</div><div class="kpi-value">${data.ack_roundtrip_mean_ms != null ? data.ack_roundtrip_mean_ms + ' ms' : '--'}</div></div>
        </div>
        <pre class="code-box">${JSON.stringify(data, null, 2)}</pre>`;
    } catch (e) {
      document.getElementById('analyticsSummaryBox').innerHTML = `<p class="muted">Analytics unavailable: ${e.message}</p>`;
    }
  }

  async function refreshFacilities() {
    const q = (document.getElementById('facilityQuery') || {}).value || '';
    const ftype = (document.getElementById('facilityTypeFilter') || {}).value || '';
    try {
      const data = await apiFetch(`/api/facilities/search?q=${encodeURIComponent(q)}&facility_type=${encodeURIComponent(ftype)}&limit=30`);
      document.getElementById('facilitiesTable').innerHTML = renderTable(
        ['ID', 'Name', 'Type', 'City', 'State', 'Capabilities Verified'],
        (data.facilities || []).map(f => [
          f.facility_id, f.name, f.facility_type, f.city, f.state, f.capabilities_verified ? 'YES' : 'UNVERIFIED (CACHE)'
        ])
      );
    } catch (e) {
      document.getElementById('facilitiesTable').innerHTML = `<p class="muted">Facilities unavailable: ${e.message}</p>`;
    }
  }

  function renderTable(headers, rows) {
    if (!rows.length) return '<p class="muted">No records available.</p>';
    const thead = '<tr>' + headers.map(h => `<th>${h}</th>`).join('') + '</tr>';
    const tbody = rows.map(r => '<tr>' + r.map(c => `<td>${c}</td>`).join('') + '</tr>').join('');
    return `<div style="overflow-x:auto"><table><thead>${thead}</thead><tbody>${tbody}</tbody></table></div>`;
  }

  async function refreshAll() {
    const pill = document.getElementById('connPill');
    try {
      const health = await fetch(apiBase + '/health').then(r => r.json());
      const dbOk = health.database && health.database.connected;
      pill.textContent = dbOk ? 'Backend & DB Online' : 'DB Disconnected';
      pill.className = 'status-pill ' + (dbOk ? 'status-ok' : 'status-err');
      document.getElementById('healthJson').textContent = JSON.stringify(health, null, 2);
    } catch (e) {
      pill.textContent = 'Backend Unreachable';
      pill.className = 'status-pill status-err';
      document.getElementById('healthJson').textContent = String(e);
      return;
    }

    try {
      const ov = await apiFetch('/api/admin/overview');
      const kpis = [
        ['Active Emergencies', ov.active_emergencies],
        ['Fresh Participants', `${ov.participating_vehicles_fresh} / ${ov.participating_vehicles_total}`],
        ['Live Alerts Dispatched', ov.live_alerts_dispatched],
        ['Confirmed Device Receipts', ov.confirmed_device_receipts],
        ['Live Acknowledgements', ov.live_acknowledgements],
        ['Enrolled Units', ov.enrolled_emergency_units],
        ['WS Clients', (ov.websocket_active?.emergency_clients || 0) + (ov.websocket_active?.driver_clients || 0)],
      ];
      document.getElementById('overviewKpis').innerHTML = kpis.map(([l, v]) => `
        <div class="card">
          <div class="kpi-label">${l}</div>
          <div class="kpi-value">${v}</div>
        </div>`).join('');
    } catch (_) {}

    try {
      const emgs = await apiFetch('/api/admin/emergencies');
      const active = (emgs.emergencies || []).filter(e => e.status === 'ACTIVE');
      document.getElementById('activeEmergenciesTable').innerHTML = renderTable(
        ['Emergency ID', 'Unit', 'Type', 'Speed (km/h)', 'Heading', 'Route Ver', 'Mode'],
        active.map(e => [
          e.emergency_id, e.vehicle_id || e.emergency_id, e.emergency_type,
          Number(e.speed_kmh || 0).toFixed(1), Number(e.heading || 0).toFixed(0) + '°',
          e.route_version || 1, e.is_simulated ? 'SIMULATION' : 'LIVE'
        ])
      );
      document.getElementById('historyTable').innerHTML = renderTable(
        ['Emergency ID', 'Type', 'Status', 'Mode', 'Updated At', 'Report'],
        (emgs.emergencies || []).map(e => [
          e.emergency_id, e.emergency_type, e.status,
          e.is_simulated ? 'SIM' : 'LIVE', e.updated_at || '',
          `<button class="btn btn-secondary" onclick="window.__loadReport('${e.emergency_id}')">Report</button>`
        ])
      );
      updateLiveMap(active);
    } catch (_) {}

    try {
      const vehs = await apiFetch('/api/admin/vehicles?include_simulated=false');
      const enrolled = await apiFetch('/api/admin/emergency-vehicles');
      document.getElementById('vehiclesTable').innerHTML =
        '<h3>Authorized Emergency Units</h3>' +
        renderTable(
          ['Unit ID', 'Dispatch Type', 'Agency', 'Authorized', 'Updated'],
          (enrolled.emergency_vehicles || []).map(u => [
            u.vehicle_id, u.dispatch_type, u.agency_name, u.authorized ? 'YES' : 'REVOKED', u.updated_at || ''
          ])
        ) +
        '<h3 style="margin-top:16px">Participating Vehicles (Pseudonymous)</h3>' +
        renderTable(
          ['Vehicle ID', 'Sharing', 'Speed', 'Age (s)', 'Freshness'],
          (vehs.vehicles || []).map(v => [
            v.vehicle_id, v.location_sharing ? 'YES' : 'APPROX',
            Number(v.speed_kmh || 0).toFixed(0) + ' km/h',
            v.telemetry_age_sec ?? '--', v.is_stale ? 'STALE' : 'FRESH'
          ])
        );
    } catch (_) {}

    try {
      const al = await apiFetch('/api/admin/alerts?include_simulated=false');
      document.getElementById('alertsTable').innerHTML = renderTable(
        ['Alert ID', 'Emergency', 'Vehicle', 'Action', 'Severity', 'Delivery State', 'Ack'],
        (al.alerts || []).map(a => [
          a.alert_id, a.emergency_id, a.vehicle_id, a.assigned_action,
          a.alert_severity || '--', a.delivery_status || 'CREATED', a.acknowledged ? 'YES' : 'NO'
        ])
      );
    } catch (_) {}

    try {
      const aud = await apiFetch('/api/admin/audit-logs');
      document.getElementById('auditTable').innerHTML = renderTable(
        ['Time', 'Action', 'Entity', 'Actor', 'Details'],
        (aud.audit_events || []).map(ev => [
          ev.created_at, ev.action, `${ev.entity_type}:${ev.entity_id}`,
          `${ev.actor_role}:${ev.actor_id}`, JSON.stringify(ev.details || {})
        ])
      );
    } catch (_) {}
  }

  function updateLiveMap(activeEmergencies) {
    if (!mapInstance && window.L) {
      mapInstance = L.map('liveMap').setView([12.9716, 77.5946], 15);
      L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
        attribution: '&copy; OpenStreetMap contributors',
      }).addTo(mapInstance);
      mapLayerGroup = L.layerGroup().addTo(mapInstance);
    }
    if (!mapLayerGroup) return;
    mapLayerGroup.clearLayers();
    document.getElementById('liveMapStatus').textContent =
      activeEmergencies.length ? `${activeEmergencies.length} active corridor(s)` : 'No active emergency missions';

    activeEmergencies.forEach(emg => {
      const coords = emg.location && emg.location.coordinates;
      if (coords && coords.length === 2) {
        const lat = coords[1], lon = coords[0];
        L.circleMarker([lat, lon], { radius: 9, color: '#C83240', fillOpacity: 0.9 })
          .bindPopup(`${emg.emergency_id} (${emg.emergency_type})`).addTo(mapLayerGroup);
        mapInstance.setView([lat, lon], 15);
      }
      const polyCoords = emg.corridor_polygon && emg.corridor_polygon.coordinates && emg.corridor_polygon.coordinates[0];
      if (polyCoords) {
        const latlngs = polyCoords.map(pt => [pt[1], pt[0]]);
        L.polygon(latlngs, { color: '#C83240', fillOpacity: 0.2 }).addTo(mapLayerGroup);
      }
    });
  }

  window.__loadReport = async function (emgId) {
    try {
      const rep = await apiFetch(`/api/emergency/${emgId}/report`);
      const box = document.getElementById('historyReportBox');
      if (box) {
        box.style.display = 'block';
        box.textContent = JSON.stringify(rep, null, 2);
      }
    } catch (e) {
      const box = document.getElementById('historyReportBox');
      if (box) {
        box.style.display = 'block';
        box.textContent = 'Report error: ' + e.message;
      }
    }
  };

  async function initResearchTab() {
    try {
      const sc = await apiFetch('/api/research/scenarios');
      const sel = document.getElementById('resScenario');
      sel.innerHTML = (sc.scenarios || []).map(s => `<option value="${s.id}">${s.name}</option>`).join('');
    } catch (_) {}
  }

  function renderReplayTick(idx) {
    if (!lastScenarioResult || !lastScenarioResult.frames || !lastScenarioResult.frames.length) return;
    const frame = lastScenarioResult.frames[idx];
    document.getElementById('tickLabel').textContent = `Tick ${frame.tick} / ${lastScenarioResult.frames.length} · Alerted: ${frame.alerted_count}`;
    const c = lastScenarioResult.classification;
    const lat = lastScenarioResult.engine_latency;
    document.getElementById('researchMetricsBox').innerHTML = `
      <div class="kpi-grid" style="margin-bottom:12px">
        <div class="card"><div class="kpi-label">Precision / Recall</div><div class="kpi-value">${c.precision} / ${c.recall}</div></div>
        <div class="card"><div class="kpi-label">F1 Score</div><div class="kpi-value">${c.f1_score}</div></div>
        <div class="card"><div class="kpi-label">Mean / P95 Engine</div><div class="kpi-value">${lat.mean_ms} / ${lat.p95_ms} ms</div></div>
        <div class="card"><div class="kpi-label">TP / FP / FN</div><div class="kpi-value">${c.tp} / ${c.fp} / ${c.fn}</div></div>
      </div>` + renderTable(
        ['Vehicle', 'Dist (m)', 'Lat Offset (m)', 'Score', 'Action', 'Safety Status'],
        (frame.evaluations || []).slice(0, 20).map(e => [
          e.vehicle_id, e.distance_m, e.lateral_offset_m, e.obstruction_score, e.assigned_action, e.safety_status
        ])
      );
  }

  document.querySelectorAll('.nav-item').forEach(btn => {
    btn.addEventListener('click', () => {
      document.querySelectorAll('.nav-item').forEach(b => b.classList.remove('active'));
      document.querySelectorAll('.tab-panel').forEach(p => p.classList.remove('active'));
      btn.classList.add('active');
      const tab = btn.dataset.tab;
      document.getElementById('tab-' + tab).classList.add('active');
      document.getElementById('pageTitle').textContent = titles[tab] || tab;
      if (tab === 'live' && mapInstance) setTimeout(() => mapInstance.invalidateSize(), 150);
    });
  });

  document.getElementById('enrollForm').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    await apiFetch('/api/admin/emergency-vehicles', {
      method: 'POST',
      body: JSON.stringify({
        vehicle_id: document.getElementById('enrollId').value.trim().toUpperCase(),
        dispatch_type: document.getElementById('enrollType').value,
        agency_name: document.getElementById('enrollAgency').value.trim(),
        authorized: true,
      }),
    });
    document.getElementById('enrollId').value = '';
    refreshAll();
  });

  document.getElementById('researchScenarioForm').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const res = await apiFetch('/api/research/run-scenario', {
      method: 'POST',
      body: JSON.stringify({
        scenario_id: document.getElementById('resScenario').value,
        algorithm_version: document.getElementById('resAlgorithm').value,
        vehicle_count: Number(document.getElementById('resCount').value),
        seed: Number(document.getElementById('resSeed').value),
        gps_noise_m: Number(document.getElementById('resNoise').value),
        stale_fraction: Number(document.getElementById('resStale').value),
        ticks: 8,
      }),
    });
    lastScenarioResult = res;
    document.getElementById('replayCard').style.display = 'block';
    document.getElementById('replaySummaryBadge').textContent = `${res.experiment_id} · ${res.algorithm_version}`;
    const scrubber = document.getElementById('tickScrubber');
    scrubber.max = String(Math.max(0, (res.frames || []).length - 1));
    scrubber.value = '0';
    renderReplayTick(0);
  });

  document.getElementById('tickScrubber').addEventListener('input', (ev) => {
    renderReplayTick(Number(ev.target.value));
  });

  document.getElementById('runBenchBtn').addEventListener('click', async () => {
    const res = await apiFetch('/api/research/benchmark', {
      method: 'POST',
      body: JSON.stringify({
        vehicle_counts: [10, 50, 100, 250],
        seed: Number(document.getElementById('resSeed').value),
        ticks_per_scale: 3,
      }),
    });
    document.getElementById('benchCard').style.display = 'block';
    document.getElementById('benchCsvLink').href = apiBase + '/api/metrics/export/' + res.csv_filename;
    document.getElementById('benchTable').innerHTML = renderTable(
      ['N', 'Algorithm', 'Precision', 'Recall', 'F1', 'Mean (ms)', 'P95 (ms)', 'P99 (ms)'],
      (res.results || []).map(r => [r.vehicle_count, r.algorithm, r.precision, r.recall, r.f1_score, r.mean_ms, r.p95_ms, r.p99_ms])
    );
  });

  document.getElementById('settingsForm').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    apiBase = document.getElementById('apiBaseInput').value.trim().replace(/\/$/, '');
    localStorage.setItem('elms_control_api_base', apiBase);
    await ensureAuth();
    refreshAll();
  });

  document.getElementById('refreshBtn').addEventListener('click', () => { refreshAll(); refreshAnalytics(); refreshFacilities(); });

  const roleSel = document.getElementById('roleSelect');
  if (roleSel) {
    roleSel.value = currentRole;
    roleSel.addEventListener('change', async () => {
      currentRole = roleSel.value;
      localStorage.setItem('elms_control_role', currentRole);
      await ensureAuth();
      refreshAll();
      refreshAnalytics();
    });
  }

  const revokeBtn = document.getElementById('revokeBtn');
  if (revokeBtn) {
    revokeBtn.addEventListener('click', async () => {
      try { await apiFetch('/api/auth/revoke', { method: 'POST' }); } catch (_) {}
      authToken = null;
      document.getElementById('authRoleBadge').textContent = 'Session: Revoked';
    });
  }

  const histSearch = document.getElementById('historySearch');
  if (histSearch) {
    histSearch.addEventListener('input', () => {
      const q = histSearch.value.trim().toLowerCase();
      document.querySelectorAll('#historyTable tbody tr').forEach(tr => {
        tr.style.display = (!q || tr.textContent.toLowerCase().includes(q)) ? '' : 'none';
      });
    });
  }

  const anaRange = document.getElementById('analyticsRange');
  if (anaRange) anaRange.addEventListener('change', refreshAnalytics);

  const exportCsvBtn = document.getElementById('exportAnalyticsCsvBtn');
  if (exportCsvBtn) {
    exportCsvBtn.addEventListener('click', () => {
      if (!lastAnalyticsData) return;
      const rows = Object.entries(lastAnalyticsData).map(([k, v]) => `"${k}","${JSON.stringify(v).replace(/"/g, '""')}"`);
      const blob = new Blob(['metric,value\n' + rows.join('\n')], { type: 'text/csv' });
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = `elms_analytics_${lastAnalyticsData.range_window}.csv`;
      a.click();
    });
  }

  const exportJsonBtn = document.getElementById('exportAnalyticsJsonBtn');
  if (exportJsonBtn) {
    exportJsonBtn.addEventListener('click', () => {
      if (!lastAnalyticsData) return;
      const blob = new Blob([JSON.stringify(lastAnalyticsData, null, 2)], { type: 'application/json' });
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = `elms_analytics_${lastAnalyticsData.range_window}.json`;
      a.click();
    });
  }

  const facQ = document.getElementById('facilityQuery');
  const facType = document.getElementById('facilityTypeFilter');
  if (facQ) facQ.addEventListener('input', refreshFacilities);
  if (facType) facType.addEventListener('change', refreshFacilities);

  document.getElementById('apiBaseInput').value = apiBase;
  ensureAuth().then(() => {
    initResearchTab();
    refreshAll();
    refreshAnalytics();
    refreshFacilities();
  });
})();
