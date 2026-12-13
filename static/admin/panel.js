const node = (id) => document.getElementById(id);
const signIn = node('sign-in');
const signOutButton = node('sign-out');
const refresh = node('refresh');
const kinds = {scan: 'Skan', cv: 'CV', delete_account: 'Hesab silinməsi'};
const states = {
  queued: 'Gözləyir', running: 'İcra olunur', completed: 'Tamamlanıb', failed: 'Uğursuz',
  healthy: 'Sağlam', unhealthy: 'Xəta', starting: 'Başlayır', exited: 'Dayanıb',
  missing: 'Tapılmadı', restarting: 'Yenidən başlayır',
};
const serviceNames = {web: 'Veb', api: 'API', db: 'PostgreSQL', worker: 'Worker', ai: 'AI',
  collector: 'Collector', 'worker-cv': 'CV worker-i'};
const dateFormat = new Intl.DateTimeFormat('az-AZ', {dateStyle: 'short', timeStyle: 'short'});
let currentUser;
let pending;

function notice(text = '') {
  node('message').textContent = text;
  node('message').hidden = !text;
}

function date(value) {
  return value ? dateFormat.format(new Date(value)) : '—';
}

function element(tag, text, className) {
  const result = document.createElement(tag);
  result.textContent = text;
  if (className) result.className = className;
  return result;
}

function rows(id, values, columnCount, empty) {
  const body = node(id);
  body.replaceChildren();
  for (const valuesOfRow of values) {
    const row = document.createElement('tr');
    row.append(...valuesOfRow.map((value) => element('td', value)));
    body.append(row);
  }
  if (!values.length) {
    const row = document.createElement('tr');
    const cell = element('td', empty);
    cell.colSpan = columnCount;
    row.append(cell);
    body.append(row);
  }
}

function render(data) {
  node('updated').textContent = `${data.environment === 'production' ? 'Production' : 'Oracle pilotu'} · ${date(data.generated_at)}`;
  const queue = data.queue ?? [];
  const backup = data.backup;
  const overview = node('overview');
  overview.replaceChildren();
  for (const [label, value] of [
    ['Gözləyən işlər', data.queue === null ? '—' : queue.filter((job) => job.status === 'queued').reduce((sum, job) => sum + job.count, 0)],
    ['Uğursuz işlər', data.queue === null ? '—' : queue.filter((job) => job.status === 'failed').reduce((sum, job) => sum + job.count, 0)],
    [backup?.mode === 'offsite' ? 'Son bulud nüsxəsi' : 'VM-də son şifrəli nüsxə', date(backup?.latest_at)],
  ]) {
    const card = document.createElement('article');
    card.append(element('p', label), element('strong', value));
    overview.append(card);
  }
  const services = node('services');
  services.replaceChildren();
  for (const {name, state, health} of data.services ?? []) {
    const item = document.createElement('li');
    const good = state === 'running' && ['healthy', 'none'].includes(health);
    item.append(element('strong', serviceNames[name] ?? name), element('span',
      health === 'none' && good ? 'İşləyir' : states[health === 'none' ? state : health] ?? 'Naməlum',
      good ? '' : 'problem'));
    services.append(item);
  }
  if (!services.childElementCount) services.append(element('li', 'Servis göstəriciləri alınmadı.'));
  rows('queue', queue.map((job) => [kinds[job.kind] ?? job.kind, states[job.status] ?? job.status,
    job.count, date(job.oldest_at)]), 4, data.queue === null ? 'Növbə göstəriciləri alınmadı.' : 'Növbədə qeyd yoxdur.');
  rows('sources', (data.sources ?? []).map((source) => {
    const old = Date.now() - Date.parse(source.refreshed_at) > 8 * 3600_000;
    return [source.source, date(source.refreshed_at), source.refresh_failed ? 'Son cəhd uğursuz' : old ? 'Köhnə məlumat' : 'Aktual'];
  }), 3, data.sources === null ? 'Mənbə göstəriciləri alınmadı.' : 'Mənbələr hələ yenilənməyib.');
  const alerts = [];
  if (data.stale) alerts.push('Sistem göstəriciləri gecikir.');
  if (backup?.stale) alerts.push('Son 25 saatda təsdiqlənmiş ehtiyat nüsxə yoxdur.');
  if (queue.some((job) => job.kind === 'delete_account' && job.status === 'failed')) alerts.push('Hesab silinməsi üzrə uğursuz iş var.');
  notice(alerts.join(' '));
}

async function loadStatus() {
  const user = currentUser;
  if (!user || pending === user) return;
  pending = user;
  refresh.disabled = true;
  try {
    const token = await user.getIdToken();
    const response = await fetch('/admin/api/status', {headers: {Authorization: `Bearer ${token}`}});
    if (currentUser !== user) return;
    if (response.status === 403) {
      node('dashboard').hidden = true;
      notice('Bu Google hesabının admin girişinə icazəsi yoxdur. Hesabdan çıxıb admin hesabı ilə daxil olun.');
      return;
    }
    if (!response.ok) throw new Error('API');
    const data = await response.json();
    if (currentUser === user) {
      render(data);
      node('dashboard').hidden = false;
    }
  } catch {
    if (currentUser === user) notice('Sistem göstəricilərini yükləmək mümkün olmadı. Bir az sonra yenidən cəhd edin.');
  } finally {
    if (pending === user) pending = undefined;
    if (currentUser === user) refresh.disabled = false;
  }
}

async function start() {
  const sdk = 'https://www.gstatic.com/firebasejs/12.1.0';
  const [{initializeApp}, firebase, response] = await Promise.all([
    import(`${sdk}/firebase-app.js`), import(`${sdk}/firebase-auth.js`), fetch('/admin/api/config'),
  ]);
  if (!response.ok) throw new Error('Firebase config');
  const auth = firebase.getAuth(initializeApp(await response.json()));
  await firebase.setPersistence(auth, firebase.browserSessionPersistence);
  firebase.onAuthStateChanged(auth, (user) => {
    currentUser = user;
    node('login').hidden = Boolean(user);
    signOutButton.hidden = !user;
    node('dashboard').hidden = true;
    notice();
    if (user) loadStatus();
  });
  signIn.disabled = false;
  signIn.addEventListener('click', async () => {
    signIn.disabled = true;
    notice();
    try {
      await firebase.signInWithPopup(auth, new firebase.GoogleAuthProvider());
    } catch (error) {
      const messages = {
        'auth/popup-closed-by-user': 'Giriş pəncərəsi bağlandı.',
        'auth/popup-blocked': 'Brauzerdə giriş pəncərəsinə icazə verin.',
        'auth/unauthorized-domain': 'Bu ünvan Firebase girişinə icazəli deyil. Paneli localhost tunel ünvanından açın.',
      };
      notice(messages[error.code] ?? 'Google girişi alınmadı. Yenidən cəhd edin.');
    } finally {
      signIn.disabled = false;
    }
  });
  signOutButton.addEventListener('click', () => firebase.signOut(auth).catch(() => notice('Çıxış alınmadı.')));
  refresh.addEventListener('click', loadStatus);
  setInterval(() => { if (!document.hidden) loadStatus(); }, 30_000);
}

start().catch(() => notice('Google girişini yükləmək mümkün olmadı. Səhifəni yeniləyin.'));
