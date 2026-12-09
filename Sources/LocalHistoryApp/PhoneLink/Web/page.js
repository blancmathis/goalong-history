(function () {
  'use strict';

  // The link token lives in this origin's localStorage (docs/NETWORK.md, « Web page »). The password is never kept:
  // it is read from the field, sent once to the Mac, and the field is emptied at once.
  var STORE_KEY = 'goalong.link.v1';
  var DEVICE_KEY = 'goalong.link.deviceId';
  var APP_VERSION = 'web-1';
  var REFRESH_MS = 60000;
  var VIEWS = ['today', 'plan', 'limits', 'link'];

  var memory = {};
  var state = {
    link: null, view: 'today', status: null, today: null, lists: null, plan: null, planMissing: false,
    offline: null, loadedAt: null, refreshing: false, timeZone: null, storageOK: true
  };
  var pending = null;      // the pause being asked: {listId, kind, minutes}
  var waitTimer = null;
  var toastTimer = null;

  function byId(id) { return document.getElementById(id); }
  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }
  function clear(node) { while (node.firstChild) node.removeChild(node.firstChild); }
  function show(node, on) { node.hidden = !on; }
  function add(parent) { for (var i = 1; i < arguments.length; i++) if (arguments[i]) parent.appendChild(arguments[i]); return parent; }

  // MARK: storage

  function storageGet(key) {
    try { var value = window.localStorage.getItem(key); return value === null ? (memory[key] || null) : value; }
    catch (error) { return memory[key] || null; }
  }
  function storageSet(key, value) {
    memory[key] = value;
    try { window.localStorage.setItem(key, value); return true; } catch (error) { return false; }
  }
  function storageRemove(key) {
    delete memory[key];
    try { window.localStorage.removeItem(key); } catch (error) { /* nothing kept */ }
  }
  function loadLink() {
    try {
      var value = JSON.parse(storageGet(STORE_KEY) || 'null');
      return value && typeof value.token === 'string' && value.token ? value : null;
    } catch (error) { return null; }
  }
  // A page served over plain HTTP from 100.x is not a secure context: crypto.randomUUID is missing there, getRandomValues is not.
  function newUUID() {
    var bytes = new Uint8Array(16);
    window.crypto.getRandomValues(bytes);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    var hex = [];
    for (var i = 0; i < 16; i++) hex.push((bytes[i] + 0x100).toString(16).slice(1));
    return hex.slice(0, 4).join('') + '-' + hex.slice(4, 6).join('') + '-' + hex.slice(6, 8).join('') + '-' +
      hex.slice(8, 10).join('') + '-' + hex.slice(10).join('');
  }
  function deviceId() {
    var id = storageGet(DEVICE_KEY);
    if (!id || !/^[0-9a-f-]{36}$/.test(id)) { id = newUUID(); storageSet(DEVICE_KEY, id); }
    return id;
  }

  // MARK: the Mac

  // One request at a time: the Mac holds at most 4 connections per address.
  var queue = Promise.resolve();
  function api(method, path, body) {
    var token = state.link ? state.link.token : null;
    var run = function () { return send(method, path, body, token, method === 'GET' ? 1 : 0); };
    var result = queue.then(run, run);
    queue = result.then(function () {}, function () {});
    return result;
  }
  function send(method, path, body, token, retries) {
    var options = { method: method, headers: {}, cache: 'no-store', credentials: 'omit', redirect: 'error' };
    if (token) options.headers.Authorization = 'Bearer ' + token;
    if (body !== undefined) { options.headers['Content-Type'] = 'application/json'; options.body = JSON.stringify(body); }
    var timer = null;
    if (typeof AbortController === 'function') {
      var controller = new AbortController();
      options.signal = controller.signal;
      timer = setTimeout(function () { controller.abort(); }, 25000);
    }
    return fetch(path, options).then(function (response) {
      if (timer) clearTimeout(timer);
      return response.json().catch(function () { return {}; }).then(function (data) {
        if (response.ok) return data;
        var error = new Error(data && data.message ? data.message : 'Le Mac a refusé la demande.');
        error.code = data && data.error ? data.error : 'http';
        error.status = response.status;
        error.data = data || {};
        throw error;
      });
    }, function () {
      if (timer) clearTimeout(timer);
      if (retries > 0) {
        return new Promise(function (resolve) { setTimeout(resolve, 500); })
          .then(function () { return send(method, path, body, token, retries - 1); });
      }
      var error = new Error('Mac injoignable.');
      error.code = 'network';
      throw error;
    });
  }

  // MARK: words

  function formatter(options) {
    if (state.timeZone) {
      try { options.timeZone = state.timeZone; return new Intl.DateTimeFormat('fr-FR', options); }
      catch (error) { delete options.timeZone; }
    }
    return new Intl.DateTimeFormat('fr-FR', options);
  }
  function dayKey(date) {
    var parts = formatter({ year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(date), out = {};
    parts.forEach(function (part) { out[part.type] = part.value; });
    return out.year + '-' + out.month + '-' + out.day;
  }
  function clock(iso) {
    var date = new Date(iso);
    return isNaN(date.getTime()) ? '' : formatter({ hour: '2-digit', minute: '2-digit' }).format(date);
  }
  // « 14:05 », « demain 06:00 », « lun. 14 à 06:00 ».
  function moment(iso) {
    var date = new Date(iso);
    if (isNaN(date.getTime())) return '';
    var now = new Date(), time = clock(iso);
    if (dayKey(date) === dayKey(now)) return time;
    if (dayKey(date) === dayKey(new Date(now.getTime() + 86400000))) return 'demain ' + time;
    if (dayKey(date) === dayKey(new Date(now.getTime() - 86400000))) return 'hier ' + time;
    return formatter({ weekday: 'short', day: 'numeric' }).format(date) + ' à ' + time;
  }
  function duration(seconds) {
    var minutes = Math.round(seconds / 60);
    if (minutes < 1) return seconds > 0 ? 'moins d’une minute' : '0 min';
    var hours = Math.floor(minutes / 60), rest = minutes % 60;
    if (hours === 0) return rest + ' min';
    return hours + ' h' + (rest ? ' ' + (rest < 10 ? '0' : '') + rest : '');
  }
  function wait(seconds) {
    if (seconds < 90) return Math.max(1, Math.round(seconds)) + ' s';
    return duration(seconds);
  }
  var DAYS = ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];
  // ISO weekdays, 1 = Monday.
  function days(list) {
    var sorted = (list || []).slice().sort(function (a, b) { return a - b; });
    if (sorted.length === 7) return 'Tous les jours';
    if (sorted.join() === '1,2,3,4,5') return 'Du lundi au vendredi';
    if (sorted.join() === '6,7') return 'Le week-end';
    return sorted.map(function (day) { return DAYS[day - 1] || ''; }).join(' ');
  }
  function protectionName(value) {
    return value === 'password' ? 'Mot de passe' : value === 'locked' ? 'Verrouillé' : 'Libre';
  }
  function modeName(value) { return value === 'allowOnly' ? 'Autorise seulement' : 'Bloque'; }
  var ITEM_STATUS = { open: '', done: 'Fait', dropped: 'Abandonné', moved: 'Reporté' };
  var SLOT_STATE = { planned: '', active: 'En cours', done: 'Fait', skipped: 'Sauté', unscheduled: 'Sans heure' };
  var PROCESS_STATUS = {
    queued: 'En attente', running: 'En cours', waitingForYou: 'Vous attend', readyForReview: 'À relire',
    done: 'Terminé', failed: 'Échec', cancelled: 'Annulé'
  };
  function guessName() {
    var agent = navigator.userAgent || '';
    if (/iPhone/.test(agent)) return 'iPhone';
    if (/iPad/.test(agent)) return 'iPad';
    if (/Android/.test(agent)) return 'Android';
    if (/Macintosh/.test(agent)) return navigator.maxTouchPoints > 1 ? 'iPad' : 'Mac (navigateur)';
    return 'Navigateur';
  }
  function isStandalone() {
    return navigator.standalone === true ||
      (window.matchMedia && window.matchMedia('(display-mode: standalone)').matches);
  }
  function homeSteps() {
    var agent = navigator.userAgent || '';
    if (/iPhone|iPad/.test(agent) || (/Macintosh/.test(agent) && navigator.maxTouchPoints > 1)) {
      return 'Dans Safari, touchez Partager, puis « Sur l’écran d’accueil ».';
    }
    if (/Android/.test(agent)) return 'Dans le menu ⋮ du navigateur, touchez « Ajouter à l’écran d’accueil ».';
    return 'Dans le menu du navigateur, choisissez « Ajouter à l’écran d’accueil » ou « Installer ».';
  }
  function homeText() {
    if (isStandalone()) return 'Cette page est déjà sur votre écran d’accueil.';
    return homeSteps() + ' Goalong s’ouvre alors comme une app. L’icône garde sa propre liaison : reliez le téléphone depuis elle.';
  }

  // MARK: views

  function setView(view) {
    state.view = VIEWS.indexOf(view) >= 0 ? view : 'today';
    render();
    window.scrollTo(0, 0);
  }

  function render() {
    var linked = !!state.link;
    show(byId('view-pair'), !linked);
    show(byId('tabs'), linked);
    VIEWS.forEach(function (view) { show(byId('view-' + view), linked && state.view === view); });
    var buttons = byId('tabs').querySelectorAll('button');
    for (var i = 0; i < buttons.length; i++) {
      if (buttons[i].getAttribute('data-view') === state.view) buttons[i].setAttribute('aria-current', 'page');
      else buttons[i].removeAttribute('aria-current');
    }
    renderHeader();
    if (!linked) { renderPair(); return; }
    renderToday(); renderPlan(); renderLimits(); renderLink();
    var updated = byId('updated');
    show(updated, !!state.loadedAt && state.view !== 'link');
    if (state.loadedAt) updated.textContent = 'Mis à jour à ' + clock(state.loadedAt.toISOString()) + '.';
  }

  function renderHeader() {
    var line = byId('mac-line'), banner = byId('banner');
    clear(line);
    line.className = 'mac' + (state.offline ? ' off' : '');
    if (state.link) {
      add(line, el('span', 'dot'), document.createTextNode(state.link.macName || 'Mac'));
    }
    var text = state.offline;
    if (!text && !state.storageOK && state.link) {
      text = 'Ce navigateur ne garde pas la liaison (navigation privée ?). Elle sera perdue à la fermeture de la page.';
    }
    show(banner, !!text);
    banner.textContent = text || '';
  }

  function renderPair() {
    var name = byId('pair-name');
    if (!name.value) name.value = guessName();
    var hint = byId('pair-home-hint');
    show(hint, !isStandalone());
    hint.textContent = 'Conseil : ajoutez d’abord cette page à l’écran d’accueil, puis reliez le téléphone depuis l’icône. Elle garde sa propre liaison. ' + homeSteps();
  }

  function card(title) {
    var node = el('div', 'card');
    if (title) node.appendChild(el('h2', null, title));
    return node;
  }
  function row(name, value, sub) {
    var item = el('li'), line = el('div', 'row');
    add(line, el('span', 'name', name), value ? el('span', 'value', value) : null);
    item.appendChild(line);
    if (sub) item.appendChild(el('div', 'sub', sub));
    return item;
  }
  function loading(body) {
    clear(body);
    body.appendChild(add(card(), el('p', 'empty', state.offline ? 'Pas de données : le Mac ne répond pas.' : 'Chargement…')));
  }

  function listState(list) {
    if (list.pausedUntil) return 'En pause jusqu’à ' + moment(list.pausedUntil);
    if (list.activeNow) return list.activeUntil ? 'En cours jusqu’à ' + moment(list.activeUntil) : 'En cours';
    if (list.nextRange) return 'Prochaine plage : ' + moment(list.nextRange.start) + ' – ' + clock(list.nextRange.end);
    return list.quota ? 'Quota de ' + duration(list.quota.limitSeconds) + ' par jour' : 'Aucune plage à venir';
  }
  function meter(quota) {
    var bar = el('div', 'meter' + (quota.remainingSeconds <= 0 ? ' full' : '')), fill = el('span');
    var share = quota.limitSeconds > 0 ? Math.min(1, quota.usedSecondsTotal / quota.limitSeconds) : 1;
    fill.style.width = Math.round(share * 100) + '%';
    bar.setAttribute('role', 'img');
    bar.setAttribute('aria-label', duration(quota.usedSecondsTotal) + ' utilisées sur ' + duration(quota.limitSeconds));
    bar.appendChild(fill);
    return bar;
  }
  function quotaLine(quota) {
    return quota.remainingSeconds > 0
      ? 'Reste ' + duration(quota.remainingSeconds) + ' sur ' + duration(quota.limitSeconds)
      : 'Quota du jour atteint (' + duration(quota.limitSeconds) + ')';
  }

  function renderToday() {
    var body = byId('today-body');
    if (!state.today) { loading(body); return; }
    clear(body);
    var lists = state.today.lists || [];
    var active = lists.filter(function (list) { return list.activeNow; });

    var blocks = card('En ce moment');
    if (active.length === 0) {
      blocks.appendChild(el('p', 'body', 'Rien n’est bloqué sur le Mac.'));
      var next = lists.filter(function (list) { return list.nextRange; })
        .sort(function (a, b) { return a.nextRange.start < b.nextRange.start ? -1 : 1; })[0];
      if (next) blocks.appendChild(el('p', 'sub', 'Prochaine plage : « ' + next.name + ' » à ' + moment(next.nextRange.start) + '.'));
    } else {
      var rows = el('ul', 'row-list');
      active.forEach(function (list) {
        rows.appendChild(row(list.name, protectionName(list.protection), listState(list)));
      });
      blocks.appendChild(rows);
      var open = el('button', 'secondary', 'Voir les limites');
      open.type = 'button';
      open.addEventListener('click', function () { setView('limits'); });
      blocks.appendChild(open);
    }
    body.appendChild(blocks);

    var quotas = lists.filter(function (list) { return list.quota; });
    if (quotas.length) {
      var box = card('Quotas du jour'), quotaRows = el('ul', 'row-list');
      quotas.forEach(function (list) {
        var item = el('li'), line = el('div', 'row');
        add(line, el('span', 'name', list.name), el('span', 'value', duration(list.quota.usedSecondsTotal)));
        add(item, line, meter(list.quota), el('div', 'sub', quotaLine(list.quota)));
        quotaRows.appendChild(item);
      });
      body.appendChild(add(box, quotaRows));
    }

    var screen = card('Temps d’écran des téléphones');
    var devices = state.today.devices || [];
    if (devices.length === 0) {
      screen.appendChild(el('p', 'empty', 'Aucun téléphone n’a envoyé son temps d’écran aujourd’hui.'));
    } else {
      screen.appendChild(el('p', 'big', duration(state.today.totalActiveSeconds || 0)));
      var deviceRows = el('ul', 'row-list');
      devices.forEach(function (device) {
        deviceRows.appendChild(row(device.name, duration(device.activeSeconds || 0), device.asOf ? 'Relevé à ' + moment(device.asOf) : null));
      });
      screen.appendChild(deviceRows);
    }
    body.appendChild(screen);

    if (state.plan) {
      var left = (state.plan.items || []).filter(function (item) { return item.status === 'open'; }).length;
      var todo = card('À faire');
      todo.appendChild(el('p', 'body', left === 0 ? 'Tout est fait pour aujourd’hui.'
        : left === 1 ? 'Il reste 1 chose à faire.' : 'Il reste ' + left + ' choses à faire.'));
      var see = el('button', 'secondary', 'Voir le plan');
      see.type = 'button';
      see.addEventListener('click', function () { setView('plan'); });
      todo.appendChild(see);
      body.appendChild(todo);
    }
  }

  function renderPlan() {
    var body = byId('plan-body');
    if (!state.plan) {
      if (!state.planMissing) { loading(body); return; }
      clear(body);
      body.appendChild(add(card(), el('p', 'body', 'Pas de plan pour aujourd’hui.'),
        el('p', 'sub', 'Préparez votre journée dans Goalong sur le Mac (Concentration). Elle apparaîtra ici.')));
      return;
    }
    clear(body);
    var plan = state.plan;
    if (plan.intention) body.appendChild(add(card('Intention du jour'), el('p', 'body', plan.intention)));

    var items = plan.items || [];
    if (items.length) {
      var order = { open: 0, moved: 1, done: 2, dropped: 3 };
      var sorted = items.slice().sort(function (a, b) { return (order[a.status] || 0) - (order[b.status] || 0); });
      var box = card('Choses à faire'), rows = el('ul', 'row-list');
      sorted.forEach(function (item) {
        var details = [];
        if (item.project) details.push(item.project);
        if (item.estimateMinutes) details.push(duration(item.estimateMinutes * 60));
        var node = row(item.title, ITEM_STATUS[item.status] || '', details.join(' · '));
        node.className = 'item ' + item.status;
        if (item.status === 'open' && item.nextAction) node.appendChild(el('div', 'sub', 'Prochaine action : ' + item.nextAction));
        if (item.status === 'open' && item.doneWhen) node.appendChild(el('div', 'sub', 'Fini quand : ' + item.doneWhen));
        rows.appendChild(node);
      });
      body.appendChild(add(box, rows));
    }

    var agenda = plan.agenda || [];
    if (agenda.length) {
      var agendaBox = card('Agenda'), agendaRows = el('ul', 'row-list agenda');
      agenda.forEach(function (slot) {
        var item = el('li', slot.state), line = el('div', 'row');
        add(line, el('span', 'time', slot.state === 'unscheduled' ? 'Sans heure' : slot.start + ' – ' + slot.end), el('span', 'name', slot.title));
        item.appendChild(line);
        var label = slot.state === 'unscheduled' ? '' : SLOT_STATE[slot.state];
        if (label) item.appendChild(el('div', 'sub', label));
        agendaRows.appendChild(item);
      });
      body.appendChild(add(agendaBox, agendaRows));
    }

    var processes = plan.processes || [];
    if (processes.length) {
      var processBox = card('Processus des agents'), processRows = el('ul', 'row-list');
      processes.forEach(function (process) {
        var node = row(process.title, PROCESS_STATUS[process.status] || '', process.project || null);
        if (process.status === 'waitingForYou' && process.question) node.appendChild(el('p', 'question', process.question));
        processRows.appendChild(node);
      });
      body.appendChild(add(processBox, processRows));
    }
  }

  function renderLimits() {
    var body = byId('limits-body');
    if (!state.today) { loading(body); return; }
    clear(body);
    var lists = state.today.lists || [];
    if (lists.length === 0) {
      body.appendChild(add(card(), el('p', 'body', 'Aucune liste de blocage sur le Mac.'),
        el('p', 'sub', 'Créez vos listes dans Goalong sur le Mac (Blocages).')));
      return;
    }
    var details = {};
    (state.lists || []).forEach(function (list) { details[list.id] = list; });
    lists.forEach(function (list) {
      var box = el('div', 'card'), head = el('div', 'list-head');
      var badge = list.pausedUntil ? el('span', 'badge pause', 'En pause')
        : list.activeNow ? el('span', 'badge on', 'En cours') : el('span', 'badge', 'Au repos');
      add(head, el('h2', null, list.name), badge);
      add(box, head, el('p', 'sub', modeName(list.mode) + ' · ' + protectionName(list.protection)), el('p', 'state', listState(list)));
      if (list.quota) add(box, meter(list.quota), el('p', 'sub', quotaLine(list.quota)));

      if (list.activeNow && !list.pausedUntil) {
        if (list.protection === 'password') {
          var actions = el('div', 'pause-actions');
          [5, 15].forEach(function (minutes) {
            var button = el('button', null, 'Pause ' + minutes + ' min');
            button.type = 'button';
            button.addEventListener('click', function () { openPassword(list, 'pause', minutes); });
            actions.appendChild(button);
          });
          var stop = el('button', 'stop', 'Arrêter cette fois');
          stop.type = 'button';
          stop.addEventListener('click', function () { openPassword(list, 'stopOnce', null); });
          actions.appendChild(stop);
          add(box, actions, el('p', 'help', 'Avec votre mot de passe Goalong. Mêmes essais que sur le Mac.'));
        } else if (list.protection === 'locked') {
          box.appendChild(el('p', 'help', 'Plage verrouillée : elle ne peut pas être levée, ni ici ni sur le Mac.'));
        } else {
          box.appendChild(el('p', 'help', 'Cette plage se lève sur le Mac seulement.'));
        }
      }

      var detail = details[list.id];
      if (detail) {
        var more = el('details'), ranges = el('ul');
        more.appendChild(el('summary', null, 'Plages et contenu'));
        (detail.ranges || []).forEach(function (range) {
          ranges.appendChild(el('li', null, days(range.weekdays) + ', ' + range.start + ' – ' + range.end + ' · ' + protectionName(range.protection)));
        });
        if (!(detail.ranges || []).length) ranges.appendChild(el('li', null, 'Aucune plage programmée.'));
        var count = [];
        var apps = (detail.apps || []).length, sites = (detail.sites || []).length;
        if (apps) count.push(apps === 1 ? '1 app' : apps + ' apps');
        if (sites) count.push(sites === 1 ? '1 site' : sites + ' sites');
        if (count.length) ranges.appendChild(el('li', null, count.join(', ')));
        if (detail.quotaSecondsPerDay) ranges.appendChild(el('li', null, 'Quota : ' + duration(detail.quotaSecondsPerDay) + ' par jour'));
        add(more, ranges, el('p', 'help', 'Les listes se modifient sur le Mac.'));
        box.appendChild(more);
      }
      body.appendChild(box);
    });
  }

  function renderLink() {
    var body = byId('link-body');
    clear(body);
    var box = card('Ce téléphone'), rows = el('ul', 'row-list');
    rows.appendChild(row('Mac relié', (state.status && state.status.macName) || state.link.macName || 'Mac'));
    rows.appendChild(row('Nom de cet appareil', (state.status && state.status.device && state.status.device.name) || state.link.deviceName || ''));
    if (state.status && state.status.goalongVersion) rows.appendChild(row('Goalong sur le Mac', state.status.goalongVersion));
    rows.appendChild(row('État', state.offline ? 'Mac injoignable' : 'Relié'));
    body.appendChild(add(box, rows));
    byId('home-text').textContent = homeText();
  }

  // MARK: data

  function forget(message) {
    storageRemove(STORE_KEY);
    state.link = null; state.status = null; state.today = null; state.lists = null; state.plan = null;
    state.planMissing = false; state.offline = null; state.loadedAt = null; state.view = 'today';
    closeDialog(byId('password-dialog')); closeDialog(byId('unlink-dialog'));
    render();
    var error = byId('pair-error');
    show(error, !!message);
    error.textContent = message || '';
  }

  function refresh() {
    if (!state.link || state.refreshing) return Promise.resolve();
    state.refreshing = true;
    var token = state.link.token;
    var same = function () { return state.link && state.link.token === token; };
    return api('GET', '/v1/status').then(function (status) {
      if (!same()) return;
      state.status = status; state.timeZone = status.timeZone || null; state.offline = null;
      if (status.macName && status.macName !== state.link.macName) {
        state.link.macName = status.macName;
        state.storageOK = storageSet(STORE_KEY, JSON.stringify(state.link));
      }
      return api('GET', '/v1/today').then(function (today) {
        if (same()) state.today = today;
        return api('GET', '/v1/block-lists');
      }).then(function (lists) {
        if (same()) state.lists = lists.lists || [];
        return api('GET', '/v1/plan').then(function (plan) {
          if (same()) { state.plan = plan; state.planMissing = false; }
        }, function (error) {
          if (error.code !== 'notFound') throw error;
          if (same()) { state.plan = null; state.planMissing = true; }
        });
      }).then(function () { if (same()) state.loadedAt = new Date(); });
    }).catch(function (error) {
      if (!same()) return;
      if (error.code === 'unauthorized') {
        forget('Ce téléphone n’est plus relié : il a été retiré sur le Mac. Reliez-le de nouveau.');
      } else if (error.code === 'network') {
        state.offline = 'Mac injoignable. Vérifiez que Tailscale est actif sur ce téléphone, et que Goalong est ouvert sur le Mac avec la liaison allumée.';
      } else if (error.code === 'throttled') {
        state.offline = 'Trop de demandes : nouvelle lecture dans une minute.';
      } else {
        state.offline = error.message;
      }
    }).then(function () { state.refreshing = false; render(); });
  }

  // MARK: pairing

  function formatCode(raw) {
    var clean = raw.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 8);
    return clean.length > 4 ? clean.slice(0, 4) + '-' + clean.slice(4) : clean;
  }

  function submitPair(event) {
    event.preventDefault();
    var input = byId('pair-code'), error = byId('pair-error'), button = byId('pair-submit');
    var code = input.value.replace(/[^A-Za-z0-9]/g, '');
    if (code.length !== 8) {
      show(error, true);
      error.textContent = 'Le code a 8 caractères. Regardez-le sur le Mac : Réglages › Téléphone.';
      input.focus();
      return;
    }
    var name = byId('pair-name').value.trim() || guessName();
    show(error, false);
    button.disabled = true; button.textContent = 'Liaison…';
    api('POST', '/v1/pair', { code: code, deviceId: deviceId(), deviceName: name, platform: 'web', appVersion: APP_VERSION })
      .then(function (answer) {
        state.link = { token: answer.deviceToken, macName: answer.macName || 'Mac', deviceName: name };
        state.storageOK = storageSet(STORE_KEY, JSON.stringify(state.link));
        input.value = '';
        state.view = 'today';
        render();
        toast('Téléphone relié à ' + state.link.macName + '.');
        return refresh();
      }, function (failure) {
        show(error, true);
        if (failure.code === 'network') {
          error.textContent = 'Mac injoignable. Vérifiez que Tailscale est actif sur ce téléphone et sur le Mac.';
        } else if (failure.code === 'notPaired' && typeof failure.data.remainingAttempts === 'number') {
          var left = failure.data.remainingAttempts;
          error.textContent = 'Code faux. ' + (left === 1 ? 'Encore 1 essai avant que ce code soit annulé.' : 'Encore ' + left + ' essais avant que ce code soit annulé.');
        } else {
          error.textContent = failure.message;
        }
      }).then(function () { button.disabled = false; button.textContent = 'Relier'; });
  }

  // MARK: pause with the password

  function openDialog(dialog) {
    if (typeof dialog.showModal === 'function') { if (!dialog.open) dialog.showModal(); }
    else dialog.setAttribute('open', '');
  }
  function closeDialog(dialog) {
    if (typeof dialog.close === 'function') { if (dialog.open) dialog.close(); }
    else dialog.removeAttribute('open');
  }

  function resetPassword() {
    byId('password-input').value = '';
    show(byId('password-caps'), false);
  }
  function stopWait() {
    if (waitTimer) { clearInterval(waitTimer); waitTimer = null; }
    var submit = byId('password-submit');
    submit.disabled = false;
    if (pending) submit.textContent = pending.kind === 'pause' ? 'Mettre en pause' : 'Arrêter cette fois';
  }

  function openPassword(list, kind, minutes) {
    pending = { listId: list.id, kind: kind, minutes: minutes };
    byId('password-title').textContent = kind === 'pause' ? 'Pause de ' + minutes + ' min' : 'Arrêter cette fois';
    byId('password-what').textContent = kind === 'pause'
      ? '« ' + list.name + ' » sera en pause ' + minutes + ' minutes sur le Mac, puis le blocage reprend.'
      : '« ' + list.name + ' » s’arrête jusqu’à la prochaine plage.';
    show(byId('password-error'), false);
    show(byId('password-case'), true);
    resetPassword();
    stopWait();
    openDialog(byId('password-dialog'));
    byId('password-input').focus();
  }
  function closePassword() {
    resetPassword();
    stopWait();
    pending = null;
    closeDialog(byId('password-dialog'));
  }

  // A hardware keyboard tells its Caps Lock; a touch keyboard does not, so text all in capitals is flagged too.
  function checkCaps(event) {
    var caps = byId('password-caps'), value = byId('password-input').value;
    var locked = event && typeof event.getModifierState === 'function' && event.getModifierState('CapsLock');
    var letters = value.replace(/[^A-Za-zÀ-ÿ]/g, '');
    var allUpper = letters.length >= 2 && letters === letters.toUpperCase() && letters !== letters.toLowerCase();
    show(caps, !!locked || allUpper);
    caps.textContent = locked ? 'Verr. Maj est activé.' : 'Tout est en majuscules : Verr. Maj est peut-être activé.';
  }

  function holdSubmit(seconds) {
    var submit = byId('password-submit'), until = Date.now() + seconds * 1000;
    stopWait();
    submit.disabled = true;
    var tick = function () {
      var left = Math.ceil((until - Date.now()) / 1000);
      if (left <= 0) { stopWait(); return; }
      submit.textContent = 'Attendez ' + wait(left);
    };
    tick();
    waitTimer = setInterval(tick, 1000);
  }

  function submitPassword(event) {
    event.preventDefault();
    if (!pending) return;
    var input = byId('password-input'), error = byId('password-error'), submit = byId('password-submit');
    if (!input.value) {
      show(error, true); error.textContent = 'Tapez votre mot de passe Goalong.';
      input.focus();
      return;
    }
    var body = { kind: pending.kind, listId: pending.listId, password: input.value };
    if (pending.kind === 'pause') body.minutes = pending.minutes;
    var kind = pending.kind;
    // Emptied before the answer: the page never keeps the password.
    resetPassword();
    show(error, false);
    show(byId('password-case'), true);
    submit.disabled = true; submit.textContent = 'Envoi…';
    api('POST', '/v1/requests', body).then(function (answer) {
      body = null;
      closePassword();
      toast(kind === 'pause'
        ? (answer.pausedUntil ? 'En pause jusqu’à ' + moment(answer.pausedUntil) + '.' : 'Pause appliquée.')
        : 'Blocage arrêté pour cette fois.');
      return refresh();
    }, function (failure) {
      body = null;
      stopWait();
      show(error, true);
      if (failure.code === 'unauthorized') {
        forget('Ce téléphone n’est plus relié : il a été retiré sur le Mac. Reliez-le de nouveau.');
      } else if (failure.code === 'wrongPassword') {
        var left = failure.data.remainingAttempts;
        error.textContent = failure.message + (typeof left === 'number' && failure.message.indexOf('essai') < 0
          ? ' ' + (left === 1 ? 'Encore 1 essai.' : 'Encore ' + left + ' essais.') : '');
        // The Mac's refusal already says « Attention aux majuscules »: not twice.
        show(byId('password-case'), failure.message.indexOf('majuscules') < 0);
        input.focus();
      } else if (failure.code === 'throttled') {
        var seconds = failure.data.retryAfterSeconds || 60;
        error.textContent = failure.message || ('Trop d’essais. Réessayez dans ' + wait(seconds) + '.');
        holdSubmit(seconds);
      } else if (failure.code === 'timedOut') {
        error.textContent = 'Le Mac a répondu trop tard : rien n’a été appliqué. Réessayez.';
      } else if (failure.code === 'network') {
        error.textContent = 'Pas de réponse du Mac. Fermez cette fenêtre et regardez si la pause est appliquée avant de réessayer.';
        refresh();
      } else {
        error.textContent = failure.message;
        refresh();
      }
    });
  }

  // MARK: unlink

  function unlink() {
    var button = byId('unlink-confirm');
    button.disabled = true;
    // The Mac forgets the token; the page forgets it whatever the Mac answers.
    api('POST', '/v1/unpair', {}).then(function () { return null; }, function (failure) {
      return failure.code === 'unauthorized' ? null
        : 'Liaison retirée de ce téléphone. Le Mac n’a pas répondu : retirez aussi cet appareil sur le Mac (Réglages › Téléphone).';
    }).then(function (message) {
      button.disabled = false;
      forget(message);
      if (!message) toast('Liaison retirée.');
    });
  }

  function toast(text) {
    var node = byId('toast');
    node.textContent = text;
    show(node, true);
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { show(node, false); }, 4000);
  }

  // MARK: start

  function start() {
    state.link = loadLink();
    byId('pair-form').addEventListener('submit', submitPair);
    byId('pair-code').addEventListener('input', function (event) { event.target.value = formatCode(event.target.value); });
    byId('tabs').addEventListener('click', function (event) {
      var button = event.target.closest ? event.target.closest('button[data-view]') : null;
      if (button) setView(button.getAttribute('data-view'));
    });
    var refreshers = document.querySelectorAll('[data-refresh]');
    for (var i = 0; i < refreshers.length; i++) refreshers[i].addEventListener('click', function () { refresh(); });

    var password = byId('password-input');
    byId('password-form').addEventListener('submit', submitPassword);
    byId('password-cancel').addEventListener('click', closePassword);
    byId('password-dialog').addEventListener('close', function () { resetPassword(); stopWait(); pending = null; });
    ['keydown', 'keyup', 'input'].forEach(function (name) { password.addEventListener(name, checkCaps); });

    byId('unlink-open').addEventListener('click', function () { openDialog(byId('unlink-dialog')); });
    byId('unlink-cancel').addEventListener('click', function () { closeDialog(byId('unlink-dialog')); });
    byId('unlink-confirm').addEventListener('click', unlink);

    document.addEventListener('visibilitychange', function () {
      if (document.visibilityState === 'visible') { refresh(); return; }
      // Left the page: a typed password does not stay in the field.
      if (!byId('password-submit').disabled || waitTimer) resetPassword();
    });
    window.addEventListener('pagehide', resetPassword);
    setInterval(function () { if (document.visibilityState === 'visible') refresh(); }, REFRESH_MS);

    render();
    refresh();
  }

  start();
})();
