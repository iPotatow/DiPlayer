'use strict';

const $ = id => document.getElementById(id);
const paths = {
    play: 'M7 3v18l14-9z',
    pause: 'M5 4h5v16H5z M14 4h5v16h-5z',
    next: 'M3 4l13 8-13 8z M17 4h4v16h-4z',
    prev: 'M21 4L8 12l13 8z M3 4h4v16H3z',
    playCircle: 'M12 1a11 11 0 1 0 0 22 11 11 0 0 0 0-22m0 2a9 9 0 1 1 0 18 9 9 0 0 1 0-18M9 7v10l8-5z',
    usb: 'M8 1h8v6a3 3 0 0 1 3 3v10a3 3 0 0 1-3 3H8a3 3 0 0 1-3-3V10a3 3 0 0 1 3-3zm2 2v4h4V3zm-2 6a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1V10a1 1 0 0 0-1-1z',
    folder: 'M2 6a2 2 0 0 1 2-2h6l3 3h7a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2z',
    music: 'M9 5v12a4 3 0 1 1-2-2.6V4l14-3v13a4 3 0 1 1-2-2.6V6z',
    queue: 'M2 4h19v2H2zm0 6h12v2H2zm0 6h10v2H2zm14-6 7 6-7 6z',
    chevron: 'm9 3 9 9-9 9-2-2 7-7-7-7z',
    close: 'm5 3 7 7 7-7 2 2-7 7 7 7-2 2-7-7-7 7-2-2 7-7-7-7z',
    warning: 'M12 2 1 22h22zm0 4 8 14H4zm-1 5h2v4h-2zm0 6h2v2h-2z',
    up: 'm12 4 8 8-2 2-5-5v12h-2V9l-5 5-2-2z',
    down: 'm12 20-8-8 2-2 5 5V3h2v12l5-5 2 2z'
};

function icon(name) {
    return '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' + paths[name] + '"/></svg>';
}

function node(tag, className, label) {
    const element = document.createElement(tag);
    element.className = className || '';
    if (label !== undefined) element.textContent = label;
    return element;
}

function action(label, handler, className) {
    const button = node('button', className, label);
    button.onclick = handler;
    return button;
}

function fmt(ms) {
    const seconds = Math.floor(Math.max(0, ms || 0) / 1000);
    return Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0');
}

const screenTabs = {home: 'homeTab', library: 'lib', player: 'now'};
const sliders = [$('progress'), $('miniProgress')];
const queueButtons = [$('expand'), $('miniQueue')];
let tracks = [], byId = new Map(), order = [];
let id = '', pos = 0, duration = 0, playing = false, dragging = false;
let screen = 'home', tab = 'folders', folder = null, label = '', demo = false;
let scanState = 'loading', scanError = '', failed = false, noticeTimer;
let lyrics = [], lyricIndex = -1, lyricRequest = 0;
let opened = false, queueTrigger = null;

function message(text) {
    clearTimeout(noticeTimer);
    $('notice').textContent = text;
    $('notice').hidden = false;
    noticeTimer = setTimeout(() => { $('notice').hidden = true; }, 4000);
}

function save() {
    if (!id) return;
    try { localStorage.setItem('resume', JSON.stringify({id, pos, order})); }
    catch (error) { /* Playback can continue when storage is unavailable. */ }
}

function jacket(track, eager = false, onCover) {
    const box = node('span', 'jacket paper');
    const image = new Image();
    image.alt = '';
    image.loading = eager ? 'eager' : 'lazy';
    box.appendChild(node('strong', '', track.title));
    image.onload = () => {
        box.classList.remove('paper');
        if (onCover) onCover(image);
    };
    box.appendChild(image);
    image.src = track.art;
    return box;
}

function updateCoverTint(image) {
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 12;
    const context = canvas.getContext('2d');
    if (!context) return;
    try {
        context.drawImage(image, 0, 0, 12, 12);
        const pixels = context.getImageData(0, 0, 12, 12).data;
        const totals = [0, 0, 0];
        let weightTotal = 0;
        for (let i = 0; i < pixels.length; i += 4) {
            const peak = Math.max(pixels[i], pixels[i + 1], pixels[i + 2]);
            const low = Math.min(pixels[i], pixels[i + 1], pixels[i + 2]);
            const weight = peak - low + 12;
            for (let channel = 0; channel < 3; channel++) totals[channel] += pixels[i + channel] * weight;
            weightTotal += weight;
        }
        $('player').style.setProperty('--cover-tint', totals.map(total => Math.round(total / weightTotal)).join(', '));
    } catch (error) { /* Keep the default tint for an unreadable cover. */ }
}

function row(track, handler, endLabel = fmt(track.ms), groupName = '') {
    const current = !groupName && track.id === id;
    const button = action('', handler, 'row' + (current ? ' current' : '') + (groupName ? ' folder-row' : ''));
    const name = node('span', 'name');
    name.appendChild(node('strong', '', groupName || track.title));
    name.appendChild(node('small', '', groupName ? endLabel : track.artist));
    button.append(jacket(track), name);
    if (groupName) {
        const end = node('span', 'glyph');
        end.innerHTML = icon('chevron');
        button.appendChild(end);
    } else {
        button.appendChild(node('span', 'duration', track.ms ? endLabel : '—'));
    }
    if (current) button.setAttribute('aria-current', 'true');
    return button;
}

function select(track, play, start = 0) {
    if (!byId.has(track)) return;
    id = track;
    duration = byId.get(id).ms || 0;
    pos = Math.max(0, duration ? Math.min(start, duration) : start);
    playing = false;
    failed = false;
    dragging = false;
    lyrics = [];
    lyricIndex = -1;
    $('lyrics').textContent = '';
    save();
    Deck.load(id, pos, play);
    lyricRequest++;
    if (byId.get(id).lyrics) Deck.lyrics(id, lyricRequest);
    render();
}

function playGroup(group, track) {
    order = group.map(item => item.id);
    screen = 'player';
    opened = false;
    window.scrollTo(0, 0);
    select(track, true);
}

function step(direction) {
    if (!order.length) return;
    const index = order.indexOf(id);
    select(order[(index + direction + order.length) % order.length], true);
}

function toggle() {
    if (failed) select(id, true, pos);
    else if (id) Deck.toggle();
}

function seek(ms) {
    if (!id) return;
    pos = Math.round(Math.max(0, Math.min(ms, duration)));
    dragging = false;
    Deck.seek(pos);
    timing();
    save();
}

function paintProgress(ms) {
    const percent = duration ? Math.min(100, 100 * ms / duration) : 0;
    for (const slider of sliders) slider.style.setProperty('--played', percent + '%');
    $('wave').style.setProperty('--played', percent + '%');
    $('elapsed').textContent = fmt(ms);
    $('miniTime').textContent = fmt(ms) + ' / ' + fmt(duration);
    highlightLyric(ms);
}

function timing() {
    if (!dragging) {
        for (const slider of sliders) {
            slider.max = duration || 1;
            slider.value = pos;
            slider.disabled = !duration;
        }
        paintProgress(pos);
    }
    $('total').textContent = fmt(duration);
    $('player').classList.toggle('is-playing', playing);
    const pressed = playing ? 'pause' : 'play';
    for (const name of ['toggle', 'miniToggle', 'resumeToggle']) {
        const button = $(name);
        if (button.dataset.icon !== pressed) {
            button.dataset.icon = pressed;
            button.innerHTML = icon(pressed);
            button.setAttribute('aria-label', playing ? '暂停' : name === 'resumeToggle' ? '继续播放' : '播放');
        }
    }
}

function parseLyrics(text) {
    const offsetMatch = text.match(/\[offset\s*:\s*([+-]?\d+)\]/i);
    const offset = offsetMatch ? Number(offsetMatch[1]) : 0;
    const timestamp = /\[(\d{1,4}):(\d{2})(?:[.:](\d{1,3}))?\]/g;
    const lines = [];
    for (const line of text.split(/\r?\n/)) {
        const marks = [];
        let match;
        while ((match = timestamp.exec(line))) {
            const fraction = ((match[3] || '') + '000').slice(0, 3);
            marks.push(Math.max(0, Number(match[1]) * 60000 + Number(match[2]) * 1000 + Number(fraction) + offset));
        }
        const words = line.replace(timestamp, '').trim();
        if (!words) continue;
        for (const time of marks) lines.push({time, words});
    }
    return lines.sort((a, b) => a.time - b.time);
}

function highlightLyric(ms) {
    if (!lyrics.length) return;
    let low = 0, high = lyrics.length;
    while (low < high) {
        const middle = (low + high) >>> 1;
        if (lyrics[middle].time <= ms) low = middle + 1;
        else high = middle;
    }
    const next = low - 1;
    if (next === lyricIndex) return;
    const panel = $('lyrics');
    if (lyricIndex >= 0) panel.children[lyricIndex].removeAttribute('aria-current');
    lyricIndex = next;
    if (next < 0) { panel.scrollTop = 0; return; }
    const active = panel.children[next];
    active.setAttribute('aria-current', 'true');
    if (screen === 'player') centerLyric();
}

function centerLyric() {
    if (lyricIndex < 0) return;
    const panel = $('lyrics');
    const active = panel.children[lyricIndex];
    panel.scrollTop += active.getBoundingClientRect().top - panel.getBoundingClientRect().top
        - (panel.clientHeight - active.offsetHeight) / 2;
}

function showLyrics(text) {
    lyrics = parseLyrics(text);
    const panel = $('lyrics');
    panel.textContent = '';
    lyricIndex = -1;
    for (const line of lyrics) panel.appendChild(action(line.words, () => seek(line.time), 'lyric'));
    renderPlayerSide();
    highlightLyric(pos);
}

function renderPlayerSide() {
    $('sideTitle').textContent = lyrics.length ? '歌词' : '接下来播放';
    $('lyrics').hidden = !lyrics.length;
    $('preview').hidden = !!lyrics.length;
    const preview = $('preview');
    preview.textContent = '';
    if (lyrics.length || !id) return;
    const next = order.slice(order.indexOf(id) + 1, order.indexOf(id) + 3);
    if (!next.length) preview.appendChild(node('p', 'muted', '已到队列末尾'));
    for (const key of next) preview.appendChild(row(byId.get(key), () => select(key, true)));
}

function queueViews() {
    if (!opened) return;
    const queue = $('queue');
    queue.textContent = '';
    $('queueCount').textContent = order.length + ' 首歌曲';
    order.forEach((key, index) => {
        const track = byId.get(key);
        const wrap = node('div', 'qrow');
        wrap.appendChild(row(track, () => select(key, true)));
        for (const direction of [-1, 1]) {
            const target = index + direction;
            const button = action('', () => {
                [order[index], order[target]] = [order[target], order[index]];
                save();
                renderPlayerSide();
                queueViews();
                queue.children[target].children[direction < 0 ? 1 : 2].focus();
            }, 'outline');
            button.disabled = target < 0 || target >= order.length;
            button.innerHTML = icon(direction < 0 ? 'up' : 'down');
            button.setAttribute('aria-label', (direction < 0 ? '上移' : '下移') + track.title);
            wrap.appendChild(button);
        }
        queue.appendChild(wrap);
    });
}

function libraryState(root) {
    const state = node('div', 'library-state');
    if (scanState === 'loading') {
        state.setAttribute('role', 'status');
        state.append(node('span', 'spinner'), node('h2', '', '正在读取音乐目录…'));
    } else {
        const glyph = node('span', 'glyph');
        const error = scanState === 'error';
        glyph.innerHTML = icon(error ? 'warning' : 'folder');
        state.append(glyph, node('h2', '', error ? '无法读取音乐目录' : '曲库为空'));
        if (error) state.appendChild(node('p', '', scanError));
        state.appendChild(action(error ? '重新选择目录' : '选择音乐目录', () => Deck.pick(), 'primary'));
        if (!error) state.appendChild(action('试听示例唱片', () => Deck.demo(), 'outline'));
    }
    root.appendChild(state);
}

function library() {
    const root = $('contents');
    root.textContent = '';
    $('libraryHead').hidden = !!folder;
    $('source').textContent = scanState === 'ready' ? label + ' · ' + tracks.length + ' 首歌曲' : '';
    $('folders').setAttribute('aria-pressed', String(tab === 'folders'));
    $('songs').setAttribute('aria-pressed', String(tab === 'songs'));
    if (scanState !== 'ready' || !tracks.length) {
        libraryState(root);
        return;
    }
    if (folder) {
        const group = tracks.filter(track => track.folder === folder);
        const hero = node('div', 'detail-hero');
        const info = node('div');
        info.append(node('h1', '', folder), node('p', 'muted', group.length + ' 首歌曲'));
        hero.append(jacket(group[0], true), info, action('▶ 全部播放', () => playGroup(group, group[0].id), 'primary'));
        root.append(action('‹ 文件夹', () => { folder = null; render(); }, 'textbtn'), hero);
        for (const track of group) root.appendChild(row(track, () => playGroup(group, track.id)));
    } else if (tab === 'songs') {
        for (const track of tracks) root.appendChild(row(track, () => playGroup(tracks, track.id)));
    } else {
        const groups = new Map();
        for (const track of tracks) {
            if (!groups.has(track.folder)) groups.set(track.folder, []);
            groups.get(track.folder).push(track);
        }
        for (const [name, group] of groups) {
            root.appendChild(row(group[0], () => { folder = name; render(); }, group.length + ' 首歌曲', name));
        }
    }
}

function render() {
    const track = byId.get(id);
    for (const [page, button] of Object.entries(screenTabs)) {
        $(page).hidden = screen !== page;
        if (screen === page) $(button).setAttribute('aria-current', 'page');
        else $(button).removeAttribute('aria-current');
    }
    $('now').disabled = !track;
    $('mini').hidden = screen === 'player' || !track;
    document.body.classList.toggle('has-mini', !$('mini').hidden);
    $('resumeCard').hidden = !track;
    $('resumeEmpty').hidden = !!track;
    const source = scanState === 'ready' ? (demo ? '示例唱片' : label)
        : scanState === 'loading' ? '正在读取音乐目录…' : '音乐目录读取失败';
    $('homeSource').textContent = source;
    if (track) {
        $('title').textContent = $('resumeTitle').textContent = $('miniTitle').textContent = track.title;
        $('artist').textContent = $('resumeArtist').textContent = track.artist;
        const visual = $('visual');
        if (visual.dataset.id !== id) {
            visual.dataset.id = id;
            $('player').style.removeProperty('--cover-tint');
            visual.textContent = '';
            visual.appendChild(jacket(track, true, image => {
                if (visual.dataset.id === track.id) updateCoverTint(image);
            }));
            for (const art of [$('resumeArt'), $('miniArt')]) {
                art.textContent = '';
                art.appendChild(jacket(track, true));
            }
        }
        renderPlayerSide();
        timing();
        centerLyric();
    }
    if (screen === 'library') library();
    syncDrawer();
    queueViews();
}

function receive(kind, data) {
    if (kind === 'loading') {
        scanState = 'loading';
        folder = null;
        render();
        return;
    }
    if (kind === 'scanError') {
        scanState = 'error';
        scanError = data;
        screen = 'library';
        folder = null;
        opened = false;
        render();
        return;
    }
    if (kind === 'failure') {
        failed = true;
        playing = false;
        timing();
        message(data);
        return;
    }
    if (kind === 'library') {
        scanState = 'ready';
        $('notice').hidden = true;
        tracks = data.tracks;
        label = data.label;
        demo = data.demo;
        tracks.sort((a, b) => a.folder.localeCompare(b.folder) || (demo ? 0 : a.title.localeCompare(b.title)));
        byId = new Map(tracks.map(track => [track.id, track]));
        let saved = {};
        try { saved = JSON.parse(localStorage.getItem('resume')) || {}; } catch (error) {}
        const resume = byId.has(saved.id);
        order = resume && Array.isArray(saved.order) ? [...new Set(saved.order.filter(key => byId.has(key)))] : [];
        if (!order.includes(saved.id)) order = tracks.map(track => track.id);
        folder = null;
        opened = false;
        if (tracks.length) select(resume ? saved.id : order[0], false, resume ? Number(saved.pos) || 0 : 0);
        else { id = ''; duration = pos = 0; playing = false; screen = 'library'; render(); }
        return;
    }
    if (kind === 'lyrics' && data.id === id && data.request === lyricRequest) showLyrics(data.text);
    if (kind === 'ended' && data === id) {
        if (order.indexOf(id) < order.length - 1) step(1);
        else select(id, false);
    }
    if (kind === 'time' && data.id === id) {
        pos = data.ms;
        duration = data.duration;
        playing = data.playing;
        timing();
        if (!dragging) save();
    }
}

function navigate(page, view) {
    screen = page;
    if (view) { tab = view; folder = null; }
    opened = false;
    window.scrollTo(0, 0);
    render();
}

function back() {
    if (opened) { closeQueue(); return true; }
    if (screen === 'library' && folder) { folder = null; render(); return true; }
    if (screen !== 'home') { navigate('home'); return true; }
    return false;
}

function closeQueue() {
    opened = false;
    syncDrawer();
    if (queueTrigger) queueTrigger.focus();
}

for (const [page, button] of Object.entries(screenTabs)) $(button).onclick = () => navigate(page);
$('miniInfo').onclick = $('resumeInfo').onclick = () => navigate('player');
$('pick').onclick = () => Deck.pick();
$('demo').onclick = () => Deck.demo();
$('homeFolders').onclick = $('folders').onclick = () => navigate('library', 'folders');
$('homeSongs').onclick = $('songs').onclick = () => navigate('library', 'songs');
for (const name of ['prev', 'miniPrev']) { $(name).innerHTML = icon('prev'); $(name).onclick = () => step(-1); }
for (const name of ['next', 'miniNext']) { $(name).innerHTML = icon('next'); $(name).onclick = () => step(1); }
$('resumeToggle').onclick = $('toggle').onclick = $('miniToggle').onclick = toggle;
for (const glyph of document.querySelectorAll('.glyph[data-icon]')) glyph.innerHTML = icon(glyph.dataset.icon);
for (const button of queueButtons) button.onclick = () => {
    queueTrigger = button;
    opened = true;
    syncDrawer();
    queueViews();
    $('close').focus();
};
$('close').onclick = $('scrim').onclick = closeQueue;
document.addEventListener('keydown', event => { if (event.key === 'Escape' && opened) closeQueue(); });

for (const slider of sliders) {
    slider.oninput = () => { dragging = true; paintProgress(Number(slider.value)); };
    slider.onchange = () => seek(Number(slider.value));
    slider.addEventListener('pointercancel', () => { dragging = false; timing(); });
}

const wavePath = 'M0 10' + 'q8 -8 16 0t16 0'.repeat(12);
const waveMarkup = className => '<svg class="' + className + '" viewBox="0 0 384 20" preserveAspectRatio="none" fill="none" stroke="currentColor" stroke-width="2.5" aria-hidden="true"><path class="wave-line" d="' + wavePath + '"/><path class="flat-line" d="M0 10H384"/></svg>';
$('wave').innerHTML = waveMarkup('') + waveMarkup('filled');
const drawer=$('drawer'), grip=$('drawerGrip');
const reduceMotion=matchMedia('(prefers-reduced-motion: reduce)');
let offset=0,speed=0,frame=0,lastFrame=0,gesture=null;
function drawOffset(){
    drawer.style.transform='translate3d('+offset+'px,0,0)';
}
function settle(){
    cancelAnimationFrame(frame);frame=0;
    const goal=opened?0:drawer.offsetWidth;
    if(reduceMotion.matches || Math.abs(offset-goal)<0.4 && Math.abs(speed)<6){
        offset=goal;speed=0;drawOffset();drawer.hidden=!opened;return;
    }
    lastFrame=performance.now();
    function advance(now){
        const dt=Math.min(0.04,Math.max(0,(now-lastFrame)/1000));lastFrame=now;
        // Exact critically damped spring step, retaining velocity across reversals.
        const delta=offset-goal,omega=22,c=speed+omega*delta,decay=Math.exp(-omega*dt);
        offset=goal+(delta+c*dt)*decay;speed=(speed-omega*c*dt)*decay;
        drawOffset();
        if(Math.abs(offset-goal)<0.4 && Math.abs(speed)<6){offset=goal;speed=0;drawOffset();drawer.hidden=!opened;frame=0;}
        else frame=requestAnimationFrame(advance);
    }
    frame=requestAnimationFrame(advance);
}
grip.addEventListener('pointerdown',e=>{
    if(gesture||e.button!==0||e.target.closest('button'))return;
    cancelAnimationFrame(frame);frame=0;
    grip.setPointerCapture(e.pointerId);
    gesture={id:e.pointerId,start:e.clientX,origin:offset,last:e.clientX,time:e.timeStamp,moved:false};
});
grip.addEventListener('pointermove',e=>{
    if(!gesture||gesture.id!==e.pointerId)return;
    const dx=e.clientX-gesture.start;
    if(!gesture.moved&&Math.abs(dx)<6)return;
    gesture.moved=true;
    const dt=e.timeStamp-gesture.time;
    if(dt>0)speed=Math.max(-3000,Math.min(3000,(e.clientX-gesture.last)*1000/dt));
    gesture.last=e.clientX;gesture.time=e.timeStamp;
    offset=Math.max(0,Math.min(drawer.offsetWidth,gesture.origin+dx));drawOffset();
});
function finishDrag(e){
    if(!gesture||gesture.id!==e.pointerId)return;
    if(e.timeStamp-gesture.time>100)speed=0;
    if(gesture.moved&&e.type==='pointerup')opened=offset+speed*.18<drawer.offsetWidth/2;
    gesture=null;syncDrawer();
    if(!opened&&queueTrigger)queueTrigger.focus();
}
grip.addEventListener('pointerup',finishDrag);
grip.addEventListener('pointercancel',finishDrag);

function syncDrawer() {
    for (const button of queueButtons) button.setAttribute('aria-expanded', String(opened));
    $('scrim').hidden = !opened;
    document.body.classList.toggle('drawer-open', opened);
    if (drawer.hidden) {
        if (!opened) return;
        drawer.hidden = false;
        offset = drawer.offsetWidth;
        speed = 0;
        drawOffset();
    }
    if (!gesture) settle();
}

if (reduceMotion.addListener) reduceMotion.addListener(() => { if (!drawer.hidden && !gesture) settle(); });
render();
Deck.ready();
