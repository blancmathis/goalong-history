(function () {
  'use strict';

  // The link token lives in this origin's localStorage (docs/NETWORK.md, « Web page »). The password is never kept:
  // it is read from the field, sent once to the Mac, and the field is emptied at once.
  var STORE_KEY = 'goalong.link.v1';
  var DEVICE_KEY = 'goalong.link.deviceId';
  // A list change that waits for its answer on the Mac: its id and its words, so a page opened again still follows it.
  var CHANGE_KEY = 'goalong.link.change';
  var APP_VERSION = 'web-1';
  var REFRESH_MS = 60000;
  var POLL_MS = 3000;          // a pending change is read again at this pace (contract: every 2 to 5 s)
  var FOLLOW_GRACE_MS = 30000; // after the Mac's window closed, a request that cannot be read is no longer followed
  var VIEWS = ['today', 'plan', 'limits', 'link'];

  var memory = {};
  var state = {
    link: null, view: 'today', status: null, today: null, lists: null, plan: null, planMissing: false, planError: null,
    offline: null, loadedAt: null, refreshing: false, timeZone: null, storageOK: true
  };
  var pending = null;      // the pause being asked: {listId, kind, minutes}
  // « Demander une modification » open for one list, with its form (never stored):
  // {listId, listName, busy, error, waitError, addOpen, days, start, end, protection, removing, removingQuota, draft, draftFor}
  var change = null;
  // The last list change asked: applied at once, waiting on the Mac, or ended and not yet dismissed:
  // {listId, listName, summary, id, status, deadline, message, asked, cancelling, cancelled, readError, stalled}
  var ticket = null;
  var changeRetryAt = 0;   // after a 429: the Mac opens no new window before this time
  var followTimer = null, following = false, tickTimer = null;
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
  // Compare calendar dates in the Mac's zone. A local day can last 23 or 25 hours.
  function dayOffset(date, from) {
    return (Date.parse(dayKey(date)) - Date.parse(dayKey(from))) / 86400000;
  }
  // « 14:05 », « demain 06:00 », « lun. 14 à 06:00 ».
  function moment(iso) {
    var date = new Date(iso);
    if (isNaN(date.getTime())) return '';
    var days = dayOffset(date, new Date()), time = clock(iso);
    if (days === 0) return time;
    if (days === 1) return 'demain ' + time;
    if (days === -1) return 'hier ' + time;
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

  // MARK: change rules

  // The words and the rules of « Demander une modification », the same as the Android app's (ChangeText.kt).
  // Pure functions: PhoneLinkWebTests runs this part of the script and gives what it builds to the Mac's own reader.
  var DAY_LETTERS = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
  var DAY_NAMES = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
  var MIN_QUOTA = 5, MAX_QUOTA = 720, WINDOW_SECONDS = 300;
  var LOCKED_NOTE = 'Cette limite a une plage verrouillée : rien ne s’en retire par une demande. Vous pouvez encore la renforcer.';
  var BLOCKING_NOTE = 'Cette limite bloque en ce moment. Jusqu’à la fin du blocage, seules les demandes qui la renforcent passent.';
  var REMOVE_QUOTA_HINT = 'Sans quota, il n’y a plus de temps permis par jour : la limite est renforcée, appliqué tout de suite. ' +
    'Remettre un quota se validera sur votre Mac.';

  function validId(value) {
    return typeof value === 'string' && /^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$/.test(value) ? value : null;
  }
  // « lun.–ven. », « week-end », « lun., mer. ».
  function weekdayWords(list) {
    var seen = {}, set = [];
    (list || []).forEach(function (day) { if (day >= 1 && day <= 7 && !seen[day]) { seen[day] = true; set.push(day); } });
    set.sort(function (a, b) { return a - b; });
    if (!set.length) return 'aucun jour';
    if (set.length === 7) return 'tous les jours';
    if (set.join() === '6,7') return 'week-end';
    var contiguous = set.every(function (day, index) { return index === 0 || day === set[index - 1] + 1; });
    if (contiguous && set.length >= 3) return DAYS[set[0] - 1] + '–' + DAYS[set[set.length - 1] - 1];
    return set.map(function (day) { return DAYS[day - 1]; }).join(', ');
  }
  function clockMinutes(text) {
    var parts = /^(\d\d):(\d\d)$/.exec(text || '');
    return parts ? Number(parts[1]) * 60 + Number(parts[2]) : null;
  }
  function rangeLine(range) {
    var start = clockMinutes(range.start), end = clockMinutes(range.end);
    return weekdayWords(range.weekdays) + ' · ' + range.start + '–' + range.end +
      (start !== null && end !== null && end <= start ? ' le lendemain' : '');
  }
  function rangeProtection(value) {
    return value === 'password' ? 'Avec mot de passe' : value === 'locked' ? 'Verrouillée' : 'Sans mot de passe';
  }
  // Four typed digits (« 0900 ») → « 09:00 », or null. The end takes « 24:00 ».
  function clockOf(digits, end) {
    if (!/^\d{4}$/.test(digits || '')) return null;
    var hour = Number(digits.slice(0, 2)), minute = Number(digits.slice(2));
    return minute < 60 && (hour < 24 || (!!end && hour === 24 && minute === 0)) ? digits.slice(0, 2) + ':' + digits.slice(2) : null;
  }
  function shownClock(digits) { return digits.length > 2 ? digits.slice(0, 2) + ':' + digits.slice(2) : digits; }
  function formDays(days) {
    return (days || []).filter(function (day, index) { return day >= 1 && day <= 7 && days.indexOf(day) === index; })
      .sort(function (a, b) { return a - b; });
  }
  // What the new range still lacks, or null when it can go.
  function rangeProblem(days, startDigits, endDigits) {
    if (!formDays(days).length) return 'Choisissez au moins un jour.';
    if ((startDigits || '').length < 4 || (endDigits || '').length < 4) return 'Tapez le début et la fin en 4 chiffres : 0900 pour 09:00.';
    var start = clockOf(startDigits, false), end = clockOf(endDigits, true);
    if (!start) return 'Début : une heure de 00:00 à 23:59.';
    if (!end) return 'Fin : une heure de 00:00 à 24:00.';
    // The same start and end would mean 24 h of blocking: too easy to do by mistake.
    if (start === end) return 'Le début et la fin sont identiques. Pour une journée entière : 00:00 à 24:00.';
    return null;
  }
  function addRangeChange(days, startDigits, endDigits, protection) {
    if (rangeProblem(days, startDigits, endDigits)) return null;
    return { type: 'addRange', weekdays: formDays(days), start: clockOf(startDigits, false), end: clockOf(endDigits, true),
      protection: protection === 'password' ? 'password' : 'none' };
  }
  function addHint(what) {
    return rangeLine(what) + '. Une plage en plus renforce la limite : elle est ajoutée tout de suite.' +
      (what.protection === 'password' ? ' Elle ne se retirera qu’avec votre mot de passe, sur le Mac.' : '');
  }
  // A password protects the list: weakening it is accepted on the Mac.
  function guarded(list) {
    return list.protection === 'password' || (list.ranges || []).some(function (range) { return range.protection === 'password'; });
  }
  // A « Verrouillé » range: nothing leaves the list and nothing weakens it by a request (the Mac answers 403).
  function hasLockedRange(list) {
    return list.protection === 'locked' || (list.ranges || []).some(function (range) { return range.protection === 'locked'; });
  }
  // A protected block runs over the list now: until it ends, the Mac answers 403 to all that weakens the list.
  // `live` is the list's row of /v1/today. `lock` also names « Difficile »; an older Mac gives `protection` only.
  function blocksNow(live) {
    return !!live && live.activeNow === true && (typeof live.lock === 'string' ? live.lock !== 'free' : live.protection !== 'none');
  }
  function removeNeedsMac(range, listProtection) { return (range.protection || listProtection) === 'password'; }
  function removeHint(range, listProtection) {
    return removeNeedsMac(range, listProtection)
      ? 'Retirer cette plage affaiblit la limite : vous validerez sur votre Mac, avec votre mot de passe.'
      : 'Cette plage est sans mot de passe : elle est retirée tout de suite, sauf si le Mac la protège autrement.';
  }
  // Steps: 5 min under 1 h, 15 min up to 3 h, 30 min after. From 5 min to 12 h.
  function nextQuota(minutes, up) {
    var step = (minutes < 60 || (minutes === 60 && !up)) ? 5 : (minutes < 180 || (minutes === 180 && !up)) ? 15 : 30;
    var next = up ? (Math.floor(minutes / step) + 1) * step : Math.floor((minutes - 1) / step) * step;
    return Math.min(MAX_QUOTA, Math.max(MIN_QUOTA, next));
  }
  // The quota is a time allowed: a higher or a new one weakens, a lower one hardens.
  function quotaWeakens(currentSeconds, draftMinutes) { return currentSeconds === null || draftMinutes * 60 > currentSeconds; }
  function quotaHint(currentSeconds, draftMinutes, isGuarded, locked, blocking) {
    var draft = draftMinutes * 60;
    var after = isGuarded ? 'vous validerez sur votre Mac, avec votre mot de passe.' : 'appliqué tout de suite si rien ne protège cette limite.';
    if (draft === currentSeconds) return 'C’est le quota actuel.';
    if (currentSeconds !== null && draft < currentSeconds) return 'Moins de temps permis : la limite est renforcée, appliqué tout de suite.';
    if (locked) return 'Plus de temps permis affaiblirait la limite : impossible par une demande, elle a une plage verrouillée.';
    // No promise of a window on the Mac: it would refuse the request.
    if (blocking) {
      return (currentSeconds === null ? 'Un quota donnerait du temps permis chaque jour : la limite serait affaiblie. Impossible'
        : 'Plus de temps permis affaiblirait la limite : impossible') + ' tant qu’elle bloque. Réessayez après la fin du blocage.';
    }
    if (currentSeconds === null) return 'Un quota donne du temps permis chaque jour : la limite est affaiblie, ' + after;
    return 'Plus de temps permis : la limite est affaiblie, ' + after;
  }
  // « Demander » only when the Mac will open its window: never for a request it would refuse.
  function quotaButton(currentSeconds, draftMinutes, isGuarded, refused) {
    return quotaWeakens(currentSeconds, draftMinutes) && isGuarded && !refused ? 'Demander ce quota' : 'Régler ce quota';
  }
  // The change in plain words, for the follow-up of the request.
  function changeSummary(what, list) {
    if (what.type === 'addRange') return 'Ajouter la plage ' + rangeLine(what) + (what.protection === 'password' ? ' (avec mot de passe)' : '');
    if (what.type === 'removeRange') {
      var found = ((list && list.ranges) || []).filter(function (range) { return range.id === what.rangeId; })[0];
      return found ? 'Retirer la plage ' + rangeLine(found) : 'Retirer une plage';
    }
    var next = what.quotaSecondsPerDay, old = list && typeof list.quotaSecondsPerDay === 'number' ? list.quotaSecondsPerDay : null;
    if (next === null) return 'Retirer le quota du jour';
    return 'Quota du jour : ' + duration(next) + (old !== null ? ' au lieu de ' + duration(old) : '');
  }
  // What goes to the Mac: the list and the change, nothing else. The password of a change is typed on the Mac only.
  function changeBody(listId, what) { return { kind: 'change', listId: listId, change: what }; }
  // Time left of the Mac's window: « 4 min 32 s », « 5 min », « 32 s ».
  function countdown(seconds) {
    var left = Math.max(0, Math.floor(seconds)), minutes = Math.floor(left / 60), rest = left % 60;
    if (minutes === 0) return rest + ' s';
    if (rest === 0) return minutes + ' min';
    return minutes + ' min ' + (rest < 10 ? '0' : '') + rest + ' s';
  }
  function retryIn(seconds, at) {
    return 'Réessayez dans ' + wait(seconds) + (seconds >= 3600 && at ? ' (à ' + clock(new Date(at).toISOString()) + ').' : '.');
  }
  function ticketTitle(t) {
    switch (t.status) {
      case 'pending': return 'En attente sur votre Mac';
      case 'applied': return t.asked ? 'Acceptée sur votre Mac' : 'Appliquée tout de suite';
      case 'declined': return 'Refusée sur votre Mac';
      case 'expired': return t.cancelled ? 'Demande annulée' : 'Demande expirée';
      case 'failed': return 'Acceptée, mais pas appliquée';
      case 'lost': return 'Demande introuvable sur le Mac';
      default: return 'Réponse inconnue du Mac';
    }
  }
  function ticketText(t) {
    switch (t.status) {
      case 'pending': return 'Validez sur votre Mac : la fenêtre « Demande de modification » y est ouverte. Tapez-y votre mot de passe Goalong, ' +
        'puis « Accepter ». Rien ne change avant.';
      case 'applied': return t.asked ? 'La limite est modifiée.' : 'La limite est modifiée. Rien à valider sur le Mac.';
      case 'declined': return t.message || 'Refusé sur le Mac. Rien n’a changé.';
      case 'expired': return t.message || (t.cancelled ? 'Rien n’a changé.' : 'Pas de réponse sur le Mac à temps. Rien n’a changé.');
      case 'failed': return t.message || 'Le Mac n’a pas pu appliquer le changement. Rien n’a changé.';
      case 'lost': return 'Le Mac ne connaît plus cette demande (Goalong a peut-être été relancé). La limite, relue à l’instant, dit si le changement est fait.';
      default: return t.message || 'Regardez la limite : elle dit si le changement est fait.';
    }
  }

  // MARK: views

  function setView(view) {
    // Leaving « Demander une modification »: a change already applied has no more to say; a wait or a refusal stays.
    if (change) { change = null; if (ticket && ticket.status === 'applied') ticket = null; }
    state.view = VIEWS.indexOf(view) >= 0 ? view : 'today';
    render();
    window.scrollTo(0, 0);
  }

  function render() {
    var linked = !!state.link;
    show(byId('view-pair'), !linked);
    show(byId('tabs'), linked);
    VIEWS.forEach(function (view) { show(byId('view-' + view), linked && state.view === view); });
    show(byId('view-change'), linked && state.view === 'change');
    var tab = state.view === 'change' ? 'limits' : state.view;
    var buttons = byId('tabs').querySelectorAll('button');
    for (var i = 0; i < buttons.length; i++) {
      if (buttons[i].getAttribute('data-view') === tab) buttons[i].setAttribute('aria-current', 'page');
      else buttons[i].removeAttribute('aria-current');
    }
    renderHeader();
    if (!linked) { renderPair(); return; }
    renderToday(); renderPlan(); renderLimits(); renderChange(); renderLink();
    tick();
    var updated = byId('updated');
    show(updated, !!state.loadedAt && state.view !== 'link');
    if (state.loadedAt) {
      updated.textContent = dayKey(state.loadedAt) === dayKey(new Date())
        ? 'Mis à jour à ' + clock(state.loadedAt.toISOString()) + '.'
        : 'Dernière mise à jour ' + moment(state.loadedAt.toISOString()) + '.';
    }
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
  function button(text, className, action) {
    var node = el('button', className, text);
    node.type = 'button';
    node.addEventListener('click', action);
    return node;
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
    if (state.planError) {
      clear(body);
      body.appendChild(add(card(), el('p', 'body', state.planError)));
      return;
    }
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
    // A list change that waits on the Mac, or its result not yet read.
    if (ticket) body.appendChild(ticketCard());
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
        add(more, ranges, el('p', 'help', 'Les apps et les sites se modifient sur le Mac.'));
        box.appendChild(more);
        box.appendChild(button('Demander une modification', 'quiet link-end', function () { openChange(list.id); }));
      }
      body.appendChild(box);
    });
  }

  // MARK: asking for a list change

  function findList(id) {
    return (state.lists || []).filter(function (list) { return list.id === id; })[0] || null;
  }
  function heldFocus(root) {
    var node = document.activeElement;
    if (!node || !node.id || !root.contains(node)) return null;
    var held = { id: node.id, at: null };
    try { held.at = node.selectionStart; } catch (error) { /* a button */ }
    return held;
  }
  function giveFocus(held) {
    var node = held ? byId(held.id) : null;
    if (!node || node.disabled) return;
    node.focus();
    if (typeof held.at === 'number' && node.setSelectionRange) { try { node.setSelectionRange(held.at, held.at); } catch (error) { /* kept at the end */ } }
  }
  function closeForms() { change.addOpen = false; change.removing = null; change.removingQuota = false; }
  function redraw(focusId) {
    renderChange();
    tick();
    var node = focusId ? byId(focusId) : null;
    if (node && !node.disabled) node.focus();
  }

  // The follow-up of the last request: waiting on the Mac (time left, « Annuler la demande »), then its result.
  // Shown in the screen of the request and at the top of « Limites ».
  function ticketCard() {
    var tone = ticket.status === 'pending' ? ' pending' : ticket.status === 'applied' ? ' applied'
      : (ticket.status === 'declined' || ticket.status === 'failed') ? ' bad' : '';
    var box = el('div', 'card ticket' + tone), row = el('div', 'choices');
    add(box, el('h2', null, ticketTitle(ticket)),
      el('p', 'what', (ticket.listName ? '« ' + ticket.listName + ' » · ' : '') + ticket.summary), el('p', 'body', ticketText(ticket)));
    if (ticket.status === 'pending') {
      var left = el('p', 'left'), bar = el('div', 'meter');
      // Counted every second: not read aloud every second.
      left.setAttribute('aria-live', 'off');
      bar.appendChild(el('span'));
      add(box, left, bar);
      if (ticket.readError) {
        box.appendChild(el('p', 'help', ticket.readError + (ticket.stalled ? ' L’état de la demande n’a pas pu être lu.' : ' Nouvelle lecture dans un instant.')));
      }
      if (ticket.stalled) row.appendChild(button('Relire', 'quiet', recheckChange));
      var cancel = button('Annuler la demande', 'quiet', cancelChange);
      cancel.disabled = !!ticket.cancelling;
      row.appendChild(cancel);
    } else {
      row.appendChild(button('OK', 'quiet', dismissTicket));
    }
    box.appendChild(row);
    return box;
  }

  function renderChange() {
    var body = byId('change-body');
    if (!change) { clear(body); return; }
    var held = heldFocus(body);
    clear(body);
    byId('change-list').textContent = 'Limite « ' + change.listName + ' »';
    var list = findList(change.listId);
    // One request at a time: the Mac opens one window.
    var enabled = !change.busy && !(ticket && ticket.status === 'pending');
    if (ticket) body.appendChild(ticketCard());
    var waiting = changeRetryAt > Date.now();
    if (change.error || waiting) {
      var notice = el('div', 'banner ' + (waiting ? 'calm' : 'warn'));
      notice.setAttribute('role', 'status');
      notice.appendChild(el('p', null, change.error || 'Le Mac demande d’attendre avant d’ouvrir une nouvelle demande.'));
      if (waiting) notice.appendChild(el('p', 'wait-left'));
      body.appendChild(notice);
    }
    // A protected list that blocks now: the Mac refuses (403) what weakens it. Said before the request.
    var live = ((state.today && state.today.lists) || []).filter(function (row) { return row.id === change.listId; })[0];
    var blocking = blocksNow(live);
    if (blocking && !change.error) body.appendChild(el('p', 'banner calm', BLOCKING_NOTE));
    if (change.busy) body.appendChild(el('p', 'sub busy', 'Envoi au Mac…'));
    if (!state.lists) {
      body.appendChild(add(card(), el('p', 'empty', state.offline ? 'Pas de données : le Mac ne répond pas.' : 'Chargement…')));
    } else if (!list) {
      body.appendChild(add(card(), el('p', 'body', 'Cette limite n’est plus sur le Mac.')));
    } else {
      body.appendChild(rangesCard(list, enabled, blocking));
      // The daily quota belongs to a list that blocks.
      if (list.mode !== 'allowOnly' || typeof list.quotaSecondsPerDay === 'number') body.appendChild(quotaCard(list, enabled, blocking));
    }
    updateAddForm();
    giveFocus(held);
  }

  function rangesCard(list, enabled, blocking) {
    var box = card('Plages'), ranges = list.ranges || [], locked = hasLockedRange(list), rows = el('ul', 'row-list');
    if (!ranges.length) box.appendChild(el('p', 'sub', 'Aucune plage pour le moment.'));
    ranges.forEach(function (range, index) {
      var item = el('li'), line = el('div', 'range-row'), words = el('div');
      var id = validId(range.id);
      // A locked range in the list, or a protected block running now: the Mac refuses every removal (it weakens the list).
      var removable = !!id && !locked && !blocking;
      add(words, el('div', 'name', rangeLine(range)), el('div', 'sub', rangeProtection(range.protection || list.protection)));
      line.appendChild(words);
      if (removable && change.removing !== id) {
        var remove = button('Retirer', 'quiet', function () { closeForms(); change.removing = id; redraw('range-keep-' + index); });
        remove.id = 'range-remove-' + index;
        remove.disabled = !enabled;
        remove.setAttribute('aria-label', 'Retirer la plage ' + rangeLine(range));
        line.appendChild(remove);
      }
      item.appendChild(line);
      if (!id) {
        item.appendChild(el('p', 'help', 'Pour la retirer d’ici, mettez Goalong à jour sur le Mac.'));
      } else if (removable && change.removing === id) {
        var keep = button('Garder la plage', 'quiet', function () { change.removing = null; redraw('range-remove-' + index); });
        keep.id = 'range-keep-' + index;
        var send = button(removeNeedsMac(range, list.protection) ? 'Demander le retrait' : 'Retirer la plage', 'primary',
          function () { submitChange({ type: 'removeRange', rangeId: id }); });
        send.id = 'range-send-' + index;
        send.disabled = !enabled;
        add(item, el('p', 'help', removeHint(range, list.protection)), add(el('div', 'choices'), keep, send));
      }
      rows.appendChild(item);
    });
    if (ranges.length) box.appendChild(rows);
    if (locked) box.appendChild(el('p', 'help', LOCKED_NOTE));
    if (change.addOpen) {
      box.appendChild(addForm(enabled));
    } else {
      var open = button('Ajouter une plage', 'secondary wide', function () { closeForms(); change.addOpen = true; redraw('day-1'); });
      open.id = 'range-add';
      open.disabled = !enabled;
      box.appendChild(open);
    }
    return box;
  }

  function dayToggle(day, enabled) {
    var on = change.days.indexOf(day) >= 0;
    var toggle = button(DAY_LETTERS[day - 1], null, function () {
      change.days = on ? change.days.filter(function (other) { return other !== day; }) : change.days.concat(day);
      redraw('day-' + day);
    });
    toggle.id = 'day-' + day;
    toggle.disabled = !enabled;
    toggle.setAttribute('aria-pressed', on ? 'true' : 'false');
    toggle.setAttribute('aria-label', DAY_NAMES[day - 1]);
    return toggle;
  }
  // « 0900 » shows as « 09:00 »: the « : » comes by itself.
  function clockField(id, label, example, key, enabled) {
    var box = el('div'), name = el('label', null, label), input = el('input');
    name.setAttribute('for', id);
    input.id = id;
    input.type = 'text';
    input.setAttribute('inputmode', 'numeric');
    input.setAttribute('autocomplete', 'off');
    input.setAttribute('aria-describedby', 'change-add-hint');
    input.maxLength = 5;
    input.placeholder = example;
    input.disabled = !enabled;
    input.value = shownClock(change[key]);
    input.addEventListener('input', function () {
      change[key] = input.value.replace(/[^0-9]/g, '').slice(0, 4);
      input.value = shownClock(change[key]);
      updateAddForm();
    });
    return add(box, name, input);
  }
  function addForm(enabled) {
    var form = el('div', 'add-form'), days = el('div', 'days'), chips = el('div', 'chips'), hint = el('p', 'help');
    days.setAttribute('role', 'group');
    days.setAttribute('aria-label', 'Jours');
    for (var day = 1; day <= 7; day++) days.appendChild(dayToggle(day, enabled));
    chips.setAttribute('role', 'group');
    chips.setAttribute('aria-label', 'Protection');
    [['none', 'Sans mot de passe'], ['password', 'Avec mot de passe']].forEach(function (pair) {
      var chip = button(pair[1], null, function () { change.protection = pair[0]; redraw('chip-' + pair[0]); });
      chip.id = 'chip-' + pair[0];
      chip.disabled = !enabled;
      chip.setAttribute('aria-pressed', change.protection === pair[0] ? 'true' : 'false');
      chips.appendChild(chip);
    });
    hint.id = 'change-add-hint';
    var cancel = button('Annuler', 'quiet', function () { change.addOpen = false; redraw('range-add'); });
    cancel.id = 'change-add-cancel';
    var send = button('Ajouter la plage', 'primary', function () {
      var what = addRangeChange(change.days, change.start, change.end, change.protection);
      if (what) submitChange(what);
    });
    send.id = 'change-add-send';
    return add(form, el('p', 'label', 'Nouvelle plage'), days,
      add(el('div', 'two'), clockField('change-start', 'Début', '09:00', 'start', enabled), clockField('change-end', 'Fin', '18:00', 'end', enabled)),
      chips, hint, add(el('div', 'choices'), cancel, send));
  }
  // The hint and the button of the new range follow what is typed, without drawing the fields again.
  function updateAddForm() {
    var hint = byId('change-add-hint'), send = byId('change-add-send');
    if (!change || !hint || !send) return;
    var what = addRangeChange(change.days, change.start, change.end, change.protection);
    hint.textContent = what ? addHint(what) : (rangeProblem(change.days, change.start, change.end) || '');
    send.disabled = !what || change.busy || !!(ticket && ticket.status === 'pending');
  }

  function quotaCard(list, enabled, blocking) {
    var current = typeof list.quotaSecondsPerDay === 'number' ? list.quotaSecondsPerDay : null;
    // A quota changed on the Mac (or applied just now): the setting starts again from the new value.
    if (change.draft === null || change.draftFor !== current) {
      change.draftFor = current;
      change.draft = Math.min(MAX_QUOTA, Math.max(1, Math.round((current === null ? 1800 : current) / 60)));
    }
    var draft = change.draft, isGuarded = guarded(list), locked = hasLockedRange(list);
    // A list with a locked range, or one that blocks now: the Mac refuses all that weakens it, so no more time allowed.
    var refused = (locked || blocking) && quotaWeakens(current, draft);
    var box = card('Quota du jour'), stepper = el('div', 'stepper'), row = el('div', 'choices');
    box.appendChild(el('p', 'sub', current !== null ? 'Temps permis par jour : ' + duration(current) + '.' : 'Pas de quota du jour pour cette limite.'));
    var less = button('−', null, function () { change.draft = nextQuota(change.draft, false); redraw('quota-less'); });
    less.id = 'quota-less';
    less.disabled = !enabled || draft <= MIN_QUOTA;
    less.setAttribute('aria-label', 'Moins de temps');
    var more = button('+', null, function () { change.draft = nextQuota(change.draft, true); redraw('quota-more'); });
    more.id = 'quota-more';
    more.disabled = !enabled || draft >= MAX_QUOTA;
    more.setAttribute('aria-label', 'Plus de temps');
    box.appendChild(add(stepper, less, el('span', 'amount', duration(draft * 60)), more));
    if (change.removingQuota && current !== null) {
      var keep = button('Garder le quota', 'quiet', function () { change.removingQuota = false; redraw('quota-drop'); });
      keep.id = 'quota-keep';
      var drop = button('Retirer le quota', 'primary', function () { submitChange({ type: 'setQuota', quotaSecondsPerDay: null }); });
      drop.id = 'quota-drop-send';
      drop.disabled = !enabled;
      add(box, el('p', 'help', REMOVE_QUOTA_HINT), add(row, keep, drop));
    } else {
      box.appendChild(el('p', 'help', quotaHint(current, draft, isGuarded, locked, blocking)));
      if (current !== null) {
        var ask = button('Retirer le quota', 'quiet spread', function () { closeForms(); change.removingQuota = true; redraw('quota-keep'); });
        ask.id = 'quota-drop';
        ask.disabled = !enabled;
        row.appendChild(ask);
      }
      var set = button(quotaButton(current, draft, isGuarded, refused), 'primary',
        function () { submitChange({ type: 'setQuota', quotaSecondsPerDay: change.draft * 60 }); });
      set.id = 'quota-set';
      set.disabled = !enabled || draft * 60 === current || refused;
      box.appendChild(add(row, set));
    }
    return box;
  }

  // The time left of a pending request and of a wait, counted every second without drawing the page again.
  function tick() {
    var now = Date.now(), busy = false, nodes, index;
    if (ticket && ticket.status === 'pending') {
      busy = true;
      var left = ticket.deadline ? Math.ceil((ticket.deadline - now) / 1000) : 0;
      nodes = document.querySelectorAll('.ticket .left');
      for (index = 0; index < nodes.length; index++) {
        nodes[index].textContent = left > 0 ? 'Encore ' + countdown(left) + '.' : 'Le délai est passé : lecture de la réponse du Mac…';
      }
      nodes = document.querySelectorAll('.ticket .meter > span');
      for (index = 0; index < nodes.length; index++) {
        nodes[index].style.width = Math.round(Math.max(0, Math.min(1, left / WINDOW_SECONDS)) * 100) + '%';
      }
    }
    if (changeRetryAt) {
      var seconds = Math.ceil((changeRetryAt - now) / 1000);
      if (seconds <= 0) {
        changeRetryAt = 0;
        if (change && change.waitError) { change.error = null; change.waitError = false; }
        render();
        return;
      }
      busy = true;
      nodes = document.querySelectorAll('.wait-left');
      for (index = 0; index < nodes.length; index++) {
        nodes[index].textContent = retryIn(seconds, changeRetryAt) + ' Ce qui renforce la limite passe sans attendre.';
      }
    }
    if (busy && !tickTimer) tickTimer = setInterval(tick, 1000);
    if (!busy && tickTimer) { clearInterval(tickTimer); tickTimer = null; }
  }

  function openChange(listId) {
    var list = findList(listId);
    if (!list) return;
    change = {
      listId: listId, listName: list.name, busy: false, error: null, waitError: false, addOpen: false, days: [1, 2, 3, 4, 5],
      start: '', end: '', protection: 'none', removing: null, removingQuota: false, draft: null, draftFor: null
    };
    state.view = 'change';
    render();
    window.scrollTo(0, 0);
  }

  // A pending request is kept so a page opened again follows it; any other state leaves nothing in the browser.
  function keepTicket() {
    if (ticket && ticket.status === 'pending' && ticket.id) {
      storageSet(CHANGE_KEY, JSON.stringify({
        id: ticket.id, listId: ticket.listId, listName: ticket.listName, summary: ticket.summary, deadline: ticket.deadline
      }));
    } else {
      storageRemove(CHANGE_KEY);
    }
  }
  function loadTicket() {
    try {
      var value = JSON.parse(storageGet(CHANGE_KEY) || 'null');
      if (!value || !validId(value.id) || typeof value.listId !== 'string') return null;
      return {
        listId: value.listId, listName: String(value.listName || ''), summary: String(value.summary || ''), id: value.id,
        status: 'pending', deadline: typeof value.deadline === 'number' ? value.deadline : null, message: null, asked: true,
        cancelling: false, cancelled: false, readError: null, stalled: false
      };
    } catch (error) { return null; }
  }
  function macWords(failure) { return failure.code === 'network' ? 'Mac injoignable.' : failure.message; }
  var REVOKED = 'Ce téléphone n’est plus relié : il a été retiré sur le Mac. Reliez-le de nouveau.';

  // Sends the request. The Mac decides: 200 = applied at once (the change hardens, or nothing protects what it
  // weakens); 202 = pending, to accept on the Mac. No password is typed here and none is sent.
  function submitChange(what) {
    if (!change || change.busy || (ticket && ticket.status === 'pending')) return;
    var listId = change.listId, listName = change.listName, token = state.link && state.link.token;
    var summary = changeSummary(what, findList(listId));
    var same = function () { return !!state.link && state.link.token === token; };
    change.busy = true; change.error = null; change.waitError = false;
    render();
    api('POST', '/v1/requests', changeBody(listId, what)).then(function (answer) {
      if (!same()) return;
      var status = typeof answer.status === 'string' ? answer.status : '', id = validId(answer.requestId);
      if (change) { change.busy = false; closeForms(); }
      if (status === 'pending' && !id) {
        if (change) change.error = 'Réponse illisible du Mac. Regardez la limite avant de redemander.';
        render();
        return refresh();
      }
      ticket = {
        listId: listId, listName: listName, summary: summary, id: id, status: status,
        deadline: status === 'pending' ? Date.now() + (typeof answer.secondsLeft === 'number' ? answer.secondsLeft : WINDOW_SECONDS) * 1000 : null,
        message: typeof answer.message === 'string' ? answer.message : null, asked: status === 'pending',
        cancelling: false, cancelled: false, readError: null, stalled: false
      };
      keepTicket();
      changeRetryAt = 0;
      render();
      window.scrollTo(0, 0);
      if (status === 'pending') { followChange(false); return null; }
      return refresh();
    }, function (failure) {
      if (!same()) return;
      if (failure.code === 'unauthorized') { forget(REVOKED); return; }
      if (change) {
        change.busy = false;
        change.error = failure.code === 'network'
          ? 'Mac injoignable. La demande n’est peut-être pas arrivée : regardez la limite avant de redemander.' : failure.message;
        // Another request is open, one was just refused, or 6 windows in the hour.
        if (failure.code === 'throttled') {
          var seconds = Math.min(86400, Number(failure.data.retryAfterSeconds) || 60);
          changeRetryAt = Date.now() + seconds * 1000;
          change.waitError = true;
        }
      }
      render();
      window.scrollTo(0, 0);
      // An answer not read, or a list or a range the Mac no longer knows: the list read again says where things are.
      if (failure.code === 'network' || failure.code === 'notFound' || failure.code === 'timedOut') refresh();
    });
  }

  // Reads the pending request again until its end. The request does not depend on it: the Mac keeps its window 300 s.
  function followChange(now) {
    if (following) return;
    if (followTimer) { if (!now) return; clearTimeout(followTimer); }
    followTimer = setTimeout(pollChange, now ? 0 : POLL_MS);
  }
  function pollChange() {
    followTimer = null;
    if (!state.link || !ticket || ticket.status !== 'pending' || !ticket.id) return;
    // A cancel is on its way: its answer will say the state.
    if (ticket.cancelling) { followChange(false); return; }
    var id = ticket.id;
    var same = function () { return !!ticket && ticket.id === id && ticket.status === 'pending'; };
    following = true;
    api('GET', '/v1/requests/' + id).then(function (read) {
      following = false;
      if (!same()) return;
      if (ticket.cancelling) { followChange(false); return; }
      changeRead(read, false);
      if (same()) followChange(false);
    }, function (failure) {
      following = false;
      if (!same()) return;
      if (failure.code === 'unauthorized') { forget(REVOKED); return; }
      if (failure.code === 'notFound') { changeRead(null, false); return; }
      // A silent Mac: its window stays open, the page reads again. Long after the deadline: the follow-up stops.
      var late = !ticket.deadline || Date.now() > ticket.deadline + FOLLOW_GRACE_MS;
      ticket.readError = macWords(failure);
      ticket.stalled = late;
      render();
      if (!late) followChange(false);
    });
  }
  // read = null: the Mac no longer knows the request (404).
  function changeRead(read, cancelled) {
    if (read && read.status === 'pending') {
      var redrawn = ticket.cancelling || ticket.readError || ticket.stalled;
      if (typeof read.secondsLeft === 'number') ticket.deadline = Date.now() + read.secondsLeft * 1000;
      ticket.cancelling = false; ticket.readError = null; ticket.stalled = false;
      if (redrawn) render(); else tick();
      return;
    }
    ticket.status = read && typeof read.status === 'string' && read.status ? read.status : 'lost';
    ticket.deadline = null;
    ticket.message = read && typeof read.message === 'string' ? read.message : null;
    ticket.cancelled = !!cancelled && ticket.status === 'expired';
    ticket.cancelling = false; ticket.readError = null; ticket.stalled = false;
    keepTicket();
    render();
    toast(ticketTitle(ticket) + '.');
    // Accepted, refused, expired or unknown: the list read again says how things stand.
    refresh();
  }
  function cancelChange() {
    if (!ticket || ticket.status !== 'pending' || ticket.cancelling || !ticket.id) return;
    var id = ticket.id;
    var same = function () { return !!ticket && ticket.id === id; };
    ticket.cancelling = true; ticket.readError = null;
    render();
    api('POST', '/v1/requests/' + id + '/cancel', {}).then(function (read) {
      if (same() && ticket.status === 'pending') changeRead(read, true);
    }, function (failure) {
      if (!same()) return;
      if (failure.code === 'unauthorized') { forget(REVOKED); return; }
      if (failure.code === 'notFound') { changeRead(null, false); return; }
      ticket.cancelling = false;
      ticket.readError = macWords(failure) + ' La demande n’est pas annulée : sa fenêtre reste ouverte sur le Mac.';
      render();
      followChange(false);
    });
  }
  // « Relire »: the follow-up had stopped (deadline passed, silent Mac).
  function recheckChange() {
    if (!ticket) return;
    ticket.readError = null; ticket.stalled = false;
    render();
    followChange(true);
  }
  function dismissTicket() {
    if (!ticket || ticket.status === 'pending') return;
    ticket = null;
    render();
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
    storageRemove(CHANGE_KEY);
    if (followTimer) { clearTimeout(followTimer); followTimer = null; }
    change = null; ticket = null; changeRetryAt = 0;
    state.link = null; state.status = null; state.today = null; state.lists = null; state.plan = null;
    state.planMissing = false; state.planError = null; state.offline = null; state.loadedAt = null; state.view = 'today';
    state.refreshing = false; state.timeZone = null;
    closeDialog(byId('password-dialog')); closeDialog(byId('unlink-dialog'));
    render();
    var error = byId('pair-error');
    show(error, !!message);
    error.textContent = message || '';
  }

  function refresh() {
    if (!state.link || state.refreshing) return Promise.resolve();
    state.refreshing = true;
    var link = state.link, nextToday, nextLists, nextPlan = null, planError = null;
    var same = function () { return state.link === link; };
    return api('GET', '/v1/status').then(function (status) {
      if (!same()) return;
      state.status = status; state.timeZone = status.timeZone || null; state.offline = null;
      if (status.macName && status.macName !== state.link.macName) {
        state.link.macName = status.macName;
        state.storageOK = storageSet(STORE_KEY, JSON.stringify(state.link));
      }
      return api('GET', '/v1/today').then(function (today) {
        if (!same()) return;
        nextToday = today;
        return api('GET', '/v1/block-lists');
      }).then(function (lists) {
        if (!same()) return;
        nextLists = lists.lists || [];
        // The Mac can cross midnight between these reads. Keep one day across all three tabs.
        return api('GET', '/v1/plan?day=' + encodeURIComponent(nextToday.day)).then(function (plan) {
          nextPlan = plan;
        }, function (error) {
          if (error.code === 'planUnavailable') planError = error.message || 'Lecture du programme impossible. Réessayez.';
          else if (error.code !== 'notFound') throw error;
        });
      }).then(function () {
        if (!same()) return;
        state.today = nextToday; state.lists = nextLists; state.plan = nextPlan;
        state.planError = planError; state.planMissing = !nextPlan && !planError;
        state.loadedAt = new Date();
      });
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
    }).then(function () {
      if (!same()) return;
      state.refreshing = false;
      render();
    });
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
    ticket = state.link ? loadTicket() : null;
    if (!ticket) storageRemove(CHANGE_KEY);
    byId('change-back').addEventListener('click', function () { setView('limits'); });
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
      if (document.visibilityState === 'visible') {
        refresh();
        if (ticket && ticket.status === 'pending' && !ticket.stalled) followChange(true);
        return;
      }
      // Left the page: a typed password does not stay in the field.
      if (!byId('password-submit').disabled || waitTimer) resetPassword();
    });
    window.addEventListener('pagehide', resetPassword);
    setInterval(function () { if (document.visibilityState === 'visible') refresh(); }, REFRESH_MS);

    render();
    refresh();
    if (ticket) followChange(true);
  }

  start();
})();
