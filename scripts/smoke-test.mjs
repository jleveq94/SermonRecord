// Runs the built app with a test pattern and a service due in the next minute, controls it the way Companion does,
// and checks that it records by itself. Usage: node scripts/smoke-test.mjs <screenshot folder>
import { spawn, execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import net from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { LineReader } from '../companion-module/src/protocol.js'

const shots = process.argv[2] ?? 'build/screenshots'
mkdirSync(shots, { recursive: true })
const root = mkdtempSync(join(tmpdir(), 'sermonrecord-'))
const data = join(root, 'data')
const movies = join(root, 'movies')
const backup = join(root, 'backup')
const planning = join(root, 'planning')
const ccb = join(root, 'ccb')
mkdirSync(data)
mkdirSync(planning)
mkdirSync(ccb)
mkdirSync(backup)
const sleep = (ms) => new Promise((done) => setTimeout(done, ms))
const check = (ok, text) => {
	if (!ok) throw new Error(text)
	console.log('ok:', text)
}

const start = new Date(Math.ceil((Date.now() + 25_000) / 60_000) * 60_000)
const stop = new Date(start.getTime() + 60_000)
const time = (d) => ({ minutes: d.getHours() * 60 + d.getMinutes() })
const weekly = { id: crypto.randomUUID(), name: 'Sunday Service', weekday: ((start.getDay() + 2) % 7) + 1, start: { minutes: 540 }, end: { minutes: 630 }, isEnabled: true }
writeFileSync(join(data, 'schedule.json'), JSON.stringify({
	weekly: [weekly],
	changes: [],
	specials: [{ id: crypto.randomUUID(), name: 'Smoke Test', day: { year: start.getFullYear(), month: start.getMonth() + 1, day: start.getDate() }, start: time(start), end: time(stop) }],
}))
writeFileSync(join(data, 'settings.json'), JSON.stringify({
	source: { testPattern: {} }, folderPath: movies, backupPath: backup, remoteEnabled: true, remotePort: 48772, remotePasscode: 'abc',
}))

let app
const launch = (tab, more = {}) => {
	app = spawn('build/SermonRecord.app/Contents/MacOS/SermonRecord', [], { env: { ...process.env, SERMONRECORD_DATA: data, SERMONRECORD_PLANNING_CENTER_TEST: planning, SERMONRECORD_CCB_TEST: ccb, SERMONRECORD_TAB: tab, ...more }, stdio: 'inherit' })
}
const screenshot = (name) => {
	try { execFileSync('screencapture', ['-x', join(shots, name + '.png')]) } catch (error) { console.log('no screenshot:', error.message) }
}

let state = null
let socket
const connect = async () => {
	for (let i = 0; i < 40; i++) {
		const ok = await new Promise((done) => {
			socket = net.connect(48772, '127.0.0.1', () => done(true)).on('error', () => done(false))
		})
		if (ok) break
		await sleep(500)
	}
	const reader = new LineReader()
	socket.on('data', (chunk) => {
		for (const line of reader.push(chunk)) {
			const message = JSON.parse(line)
			if (message.type === 'state') state = message
			else if (message.type === 'error') console.log('app says:', message.message)
		}
	})
	send({ cmd: 'hello', passcode: 'abc' })
}
const send = (message) => socket.write(JSON.stringify(message) + '\n')
const until = async (test, seconds, text) => {
	const end = Date.now() + seconds * 1000
	while (Date.now() < end) {
		if (state && test(state)) return check(true, text)
		await sleep(200)
	}
	throw new Error(`${text}: timed out. Last state: ${JSON.stringify(state)}`)
}

try {
	launch('record')
	await connect()
	await until((s) => s.videoOK, 20, 'the app is running and shows video')
	check(state.nextName === 'Smoke Test' && !state.recording, 'the next service is reported')
	send({ cmd: 'set_details', title: 'Test Sermon', speaker: 'Test Speaker' })
	await until((s) => s.title === 'Test Sermon', 5, 'Companion can set the title')

	await until((s) => s.recording && s.elapsedSeconds > 3, 100, 'the schedule started recording')
	screenshot('record')
	check(state.serviceName === 'Smoke Test' && state.remainingSeconds > 0, 'time left is reported')
	await until((s) => !s.recording, 75, 'the schedule stopped recording')
	await sleep(3000)
	check(!state.recording, 'it stayed stopped')
	const base = `${start.getFullYear()}-${String(start.getMonth() + 1).padStart(2, '0')}-${String(start.getDate()).padStart(2, '0')} - Test Sermon - Test Speaker (full recording).mov`
	check(readdirSync(movies).includes(base), 'the file is named from the sermon details')
	check(readdirSync(backup).includes(base), 'the backup copy was made')
	const seconds = JSON.parse(readFileSync(join(data, 'library.json')))[0].duration
	check(Math.abs(seconds - 60) < 3, `the recording is ${seconds.toFixed(1)} seconds long`)

	send({ cmd: 'record_toggle' })
	await until((s) => s.recording && s.elapsedSeconds >= 2, 10, 'Companion can start recording')
	send({ cmd: 'record_stop' })
	await until((s) => !s.recording, 5, 'Companion can stop recording')
	const settings = JSON.parse(readFileSync(join(data, 'settings.json')))
	check(settings.sources?.length === 1 && 'testPattern' in settings.sources[0].choice, 'settings from version 1.1 were carried over')
	send({ cmd: 'skip_next_toggle' })
	await until((s) => s.nextSkipped && s.nextName === 'Sunday Service', 5, 'Companion can skip the next service')
	// The app only sends its state when something changes, so make a change and wait for it.
	send({ cmd: 'restore_next' })
	await until((s) => !s.nextSkipped, 5, 'Companion can restore the next service')

	const log = readFileSync(join(data, 'log.txt'), 'utf8')
	check(/\[recording\] Finished .* error: none/.test(log) && /\[status\] recording/.test(log), 'the troubleshooting log is written')
	check(!log.includes('"remotePasscode":"abc"'), 'the log hides the passcode')

	// Two sources, picture in picture.
	app.kill('SIGKILL')
	await sleep(1000)
	state = null
	settings.soundLevels = { [settings.audioSource]: 20 }
	settings.sources.push({ id: crypto.randomUUID().toUpperCase(), name: 'Slides', choice: { testPattern: {} }, deckLinkMode: 0 })
	writeFileSync(join(data, 'settings.json'), JSON.stringify(settings))
	launch('record')
	await connect()
	await until((s) => s.sources.length === 2 && s.sources.every((source) => source.ok), 20, 'two sources are connected')
	await until((s) => s.audioLevel === -20, 5, 'the quiet part of the sound is recorded 20 dB louder')
	send({ cmd: 'layout', value: 'pip' })
	await until((s) => s.layout === 'pip' && s.mainSource === 1 && s.insetSource === 2, 5, 'Companion can turn on picture in picture')
	send({ cmd: 'record_start' })
	await until((s) => s.recording && s.elapsedSeconds >= 4, 15, 'picture in picture records')
	screenshot('picture-in-picture')
	await until((s) => s.alertText === 'The sound is too loud', 30, 'sound that is far too loud is reported')
	send({ cmd: 'swap_sources' })
	await until((s) => s.mainSource === 2 && s.recording, 5, 'pictures can be swapped while recording')
	send({ cmd: 'record_stop' })
	await until((s) => !s.recording, 5, 'the picture in picture recording stops')
	await sleep(2000)
	check(JSON.parse(readFileSync(join(data, 'library.json')))[0].duration > 3, 'the picture in picture recording was saved')

	// The sound, from Companion.
	send({ cmd: 'sound_change', level: -30 })
	await until((s) => s.soundLevel === -10 && s.audioLevel <= -45, 5, 'Companion can make the sound quieter')
	send({ cmd: 'sound_level', level: 0 })
	await until((s) => s.soundLevel === 0 && s.audioLevel === -40, 5, 'Companion can set the sound level')
	send({ cmd: 'mute_toggle' })
	await until((s) => s.soundMuted && s.audioLevel === -100 && s.alertText === 'The sound is muted', 5, 'Companion can mute the sound, and the app warns about it')
	send({ cmd: 'record_start' })
	await until((s) => s.recording && !s.soundMuted && s.audioLevel > -45, 10, 'a new recording starts with sound')
	send({ cmd: 'record_stop' })
	await until((s) => !s.recording, 5, 'that recording is stopped')
	await sleep(2000)
	check(JSON.parse(readFileSync(join(data, 'settings.json'))).soundLevels !== undefined, 'the level is kept')

	// A sound device that isn't there: the app says so and still records.
	app.kill('SIGKILL')
	await sleep(1000)
	state = null
	settings.soundDevice = { uid: 'missing', name: 'Dante Virtual Soundcard', left: 1, right: 2, delayMilliseconds: 0 }
	writeFileSync(join(data, 'settings.json'), JSON.stringify(settings))
	launch('record')
	await connect()
	await until((s) => s.alertText === 'No sound from Dante Virtual Soundcard', 20, 'a missing sound device is reported')
	send({ cmd: 'record_start' })
	await until((s) => s.recording && s.elapsedSeconds >= 3, 15, 'recording works without the sound device')
	send({ cmd: 'record_stop' })
	await until((s) => !s.recording, 5, 'that recording stops')
	await sleep(2000)
	check(JSON.parse(readFileSync(join(data, 'library.json')))[0].duration > 2, 'the recording without the sound device was saved')

	// Planning Center: a service that began a minute ago is recorded, with its sermon details.
	// The one-minute service from the start of this test is still in the schedule, and must not cancel it.
	app.kill('SIGKILL')
	await sleep(1000)
	state = null
	const reply = (name, body) => writeFileSync(join(planning, name + '.json'), JSON.stringify(body))
	const planStart = new Date(Date.now() - 60_000)
	const planTime = { type: 'PlanTime', id: '11', attributes: { time_type: 'service', starts_at: planStart.toISOString(), ends_at: new Date(planStart.getTime() + 3_600_000).toISOString() } }
	reply('service_types', { data: [{ type: 'ServiceType', id: '7', attributes: { name: 'Weekend' } }] })
	reply('service_types_7_plans', {
		data: [{ type: 'Plan', id: '1', attributes: { title: 'Planned Sermon', sort_date: planStart.toISOString() }, relationships: { plan_times: { data: [{ type: 'PlanTime', id: '11' }] } } }],
		included: [planTime],
	})
	reply('service_types_7_plans_1_items', { data: [{ type: 'Item', id: '1', attributes: { title: 'Scripture: John 3:16', item_type: 'item' } }] })
	reply('service_types_7_plans_1_team_members', { data: [{ type: 'PlanPerson', id: '1', attributes: { name: 'Planned Speaker', team_position_name: 'Speaker', status: 'C' } }] })
	delete settings.soundDevice
	settings.planningCenter = { isConnected: true, serviceTypes: [{ id: '7', name: 'Weekend' }], minutesEarly: 0, minutesLate: 0 }
	writeFileSync(join(data, 'settings.json'), JSON.stringify(settings))
	launch('record')
	await connect()
	await until((s) => s.recording && s.serviceName === 'Weekend' && s.elapsedSeconds >= 3, 30, 'a service from Planning Center is recorded')
	check(state.title === 'Planned Sermon' && state.speaker === 'Planned Speaker' && state.scripture === 'John 3:16', 'the sermon details came from Planning Center')
	screenshot('planning-center')
	send({ cmd: 'record_stop' })
	await until((s) => !s.recording, 5, 'that recording stops')
	await sleep(3000)
	check(!state.recording, 'it is not recorded a second time')
	check(readdirSync(movies).some((name) => name.includes('Planned Sermon - Planned Speaker - John 3.16')), 'the file is named from Planning Center')

	// Church Community Builder: the chosen event is recorded, and the other one isn't.
	app.kill('SIGKILL')
	await sleep(1000)
	state = null
	// Without the service above, which is still going on and comes first.
	writeFileSync(join(data, 'schedule.json'), JSON.stringify({ weekly: [weekly], changes: [], specials: [] }))
	const two = (n) => String(n).padStart(2, '0')
	const eventStart = new Date(Date.now() - 60_000)
	const eventEnd = new Date(eventStart.getTime() + 3_600_000)
	const clock = (d) => [d.getHours(), d.getMinutes(), d.getSeconds()].map(two).join(':')
	const item = (id, name, description) => `<item><date>${eventStart.getFullYear()}-${two(eventStart.getMonth() + 1)}-${two(eventStart.getDate())}</date><event_name ccb_id="${id}">${name}</event_name><event_description>${description}</event_description><start_time>${clock(eventStart)}</start_time><end_time>${clock(eventEnd)}</end_time></item>`
	writeFileSync(join(ccb, 'calendar.xml'), `<?xml version="1.0" encoding="UTF-8"?><ccb_api><response><items count="2">${item(1, 'Choir', '')}${item(2, 'Evening Worship', 'Welcome&lt;br /&gt;Sermon: Calendar Sermon&lt;br /&gt;Speaker: Calendar Speaker')}</items></response></ccb_api>`)
	settings.planningCenter.isConnected = false
	settings.churchCommunityBuilder = { isConnected: true, events: ['Evening Worship'], minutesEarly: 0, minutesLate: 0 }
	writeFileSync(join(data, 'settings.json'), JSON.stringify(settings))
	launch('record')
	await connect()
	await until((s) => s.recording && s.serviceName === 'Evening Worship' && s.elapsedSeconds >= 3, 30, 'an event from Church Community Builder is recorded')
	check(state.title === 'Calendar Sermon' && state.speaker === 'Calendar Speaker', 'the sermon details came from Church Community Builder')
	screenshot('church-community-builder')
	send({ cmd: 'record_stop' })
	await until((s) => !s.recording, 5, 'that recording stops too')
	await sleep(3000)
	check(!state.recording, 'it is not recorded a second time, and neither is the other event')
	check(readdirSync(movies).some((name) => name.includes('Calendar Sermon - Calendar Speaker')), 'the file is named from Church Community Builder')

	for (const tab of ['library', 'schedule', 'lighting', 'settings', 'schedule,lighting,library,record']) {
		app.kill('SIGKILL')
		await sleep(1000)
		launch(tab)
		await sleep(6000)
		check(app.exitCode === null, `the ${tab} screen opens`)
		screenshot(tab.replaceAll(',', '-'))
	}

	// The Lighting tab, with a photo in place of the test pattern. It has no paper under the chin.
	settings.churchCommunityBuilder.isConnected = false
	settings.sources.length = 1
	writeFileSync(join(data, 'settings.json'), JSON.stringify(settings))
	for (const [step, advice] of [['face', 'Face: The face is evenly lit'], ['brightness', 'Brightness: Hold up the white paper']]) {
		app.kill('SIGKILL')
		await sleep(1000)
		launch(`lighting,lighting-${step}`, { SERMONRECORD_TEST_PICTURE: join(process.cwd(), 'Tests/Pictures/speaker.jpg') })
		await sleep(8000)
		screenshot(`lighting-${step}-live`)
		const lines = readFileSync(join(data, 'log.txt'), 'utf8').split('\n').filter((line) => line.includes('[lighting]'))
		check(lines.at(-1)?.includes(advice), `the Lighting tab says "${advice}" (${lines.at(-1)})`)
	}

	// Settings > Updates. The newest release has no files yet, so the one before it is offered.
	const site = 'https://github.com/jleveq94/SermonRecord/releases'
	const releases = [['v99.1.0', []], ['v99.0.0', ['SermonRecord.dmg']]].map(([tag, files]) => ({
		tag_name: tag, name: `${tag}: A newer version`, html_url: `${site}/tag/${tag}`, draft: false, prerelease: false,
		assets: files.map((name) => ({ name, state: 'uploaded', browser_download_url: `${site}/download/${tag}/${name}` })),
	}))
	writeFileSync(join(root, 'releases.json'), JSON.stringify(releases))
	app.kill('SIGKILL')
	await sleep(1000)
	launch('settings-updates', { SERMONRECORD_UPDATES_TEST: join(root, 'releases.json') })
	await sleep(6000)
	screenshot('updates-live')
	check(/\[updates\] .*the newest is 99\.0\.0/.test(readFileSync(join(data, 'log.txt'), 'utf8')), 'the Updates page finds a newer version that can be downloaded')
	console.log('Smoke test passed')
} catch (error) {
	screenshot('failure')
	console.log(`error: ${error.message}`)
	try { console.log('::error title=App log::' + readFileSync(join(data, 'log.txt'), 'utf8').split('\n').slice(-25).join('\n').replaceAll('%', '%25').replaceAll('\n', '%0A')) } catch {}
	process.exitCode = 1
} finally {
	app?.kill('SIGKILL')
	socket?.destroy()
}
