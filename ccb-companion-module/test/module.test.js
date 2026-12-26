// Runs the whole module the way Companion does, as its own process. Set MODULE_DIR to test the packaged module instead.
import assert from 'node:assert/strict'
import { fork } from 'node:child_process'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { after, test } from 'node:test'
import { createRequire } from 'node:module'

const here = import.meta.dirname
const folder = process.env.MODULE_DIR ? path.resolve(process.env.MODULE_DIR) : path.join(here, '..')
const manifest = path.join(folder, 'companion/manifest.json')
const entry = path.join(folder, 'companion', JSON.parse(readFileSync(manifest)).runtime.entrypoint)
const EJSON = createRequire(createRequire(import.meta.url).resolve('@companion-module/base'))('ejson')

const child = fork(entry, {
	execArgv: ['--import', path.join(here, 'fake-ccb.mjs')],
	env: { ...process.env, MODULE_MANIFEST: manifest, CONNECTION_ID: 'test', VERIFICATION_TOKEN: 'token' },
	stdio: ['ignore', 'ignore', 'inherit', 'ipc'],
})
after(() => child.kill())

const state = { variables: {}, fetched: [], logs: [], feedbacks: {} }
const waiting = new Map()
let callId = 1
const call = (name, message) =>
	new Promise((resolve, reject) => {
		waiting.set(callId, { resolve, reject })
		child.send({ direction: 'call', name, payload: EJSON.stringify(message), callbackId: callId++ })
	})
child.on('message', (message) => {
	if (message.fetched) return state.fetched.push(message.fetched)
	const data = message.payload ? EJSON.parse(message.payload) : undefined
	if (message.direction === 'response') return waiting.get(message.callbackId)?.[message.success ? 'resolve' : 'reject'](data)
	const { name } = message
	if (name === 'set-status') state.status = data
	if (name === 'log-message') state.logs.push(data)
	if (name === 'setVariableDefinitions') state.definitions = data.variables.map((variable) => variable.id)
	if (name === 'setPresetDefinitions') state.presets = data.presets
	if (name === 'setVariableDefinitions' || name === 'setVariableValues') for (const { id, value } of data.newValues ?? []) state.variables[id] = value
	if (name === 'updateFeedbackValues') for (const { id, value } of data.values) state.feedbacks[id] = value
	if (message.callbackId) child.send({ direction: 'response', callbackId: message.callbackId, success: true, payload: EJSON.stringify(name === 'parseVariablesInString' ? { text: data.text, variableIds: [] } : {}) })
	if (name === 'register') state.registered = true // Its answer, sent above, must be the first message the module gets
})
const until = async (condition, what) => {
	for (const end = Date.now() + 8000; !condition(); ) {
		if (Date.now() > end) assert.fail(`${what}: ${JSON.stringify({ status: state.status, logs: state.logs, fetched: state.fetched, variables: state.variables })}`)
		await new Promise((resolve) => setTimeout(resolve, 20))
	}
}
const lookup = (options) => ({ id: 'a1', controlId: 'c1', actionId: 'lookup', options, upgradeIndex: null, disabled: false })
const sermon = { name: 'Sermon', service: 'form_responses', parameters: 'form_id=267', path: 'form_responses.form_response.last.answers.answer_value.1' }
const config = { church: 'mychurch.ccbchurch.com', username: 'user', password: 'pass:word', filter: '', days: 14, interval: 15, clock: '12', attendance: false }

test('the module in Companion', async (t) => {
	await until(() => state.registered, 'registered with Companion')
	await call('init', { label: 'ccb', isFirstInit: false, config: {}, lastUpgradeIndex: -1, actions: { a1: lookup(sermon) }, feedbacks: {
		f1: { id: 'f1', controlId: 'c1', feedbackId: 'starts_soon', options: { minutes: 10 }, image: undefined, upgradeIndex: null, disabled: false },
	} })

	await t.test('asks for settings and sends nothing without them', async () => {
		await until(() => state.status?.status === 'bad_config', 'status')
		assert.deepEqual(state.fetched, [])
		await until(() => state.definitions.includes('lookup_sermon'), 'the lookup variable exists after a restart')
	})
	await t.test('gets the calendar', async () => {
		await call('updateConfigAndLabel', { config, label: 'ccb' })
		await until(() => state.status?.status === 'ok', 'connected')
		await until(() => state.variables.next_name === 'Sunday Service', 'next event')
		await until(() => state.variables.api_daily_limit === '10000', 'usage')
		assert.match(state.variables.next_countdown, /^[45]:\d\d$/)
		await until(() => state.feedbacks.f1 === true, 'starts soon')
		assert.deepEqual(state.fetched.map((f) => f.service), ['public_calendar_listing', 'api_status'])
		assert.equal(state.fetched[0].host, 'mychurch.ccbchurch.com')
		assert.equal(state.fetched[0].auth, 'Basic ' + Buffer.from('user:pass:word').toString('base64'))
		assert.equal(state.fetched[0].redirect, 'manual')
		const countdown = state.variables.next_countdown
		await until(() => state.variables.next_countdown !== countdown, 'ticking')
	})
	await t.test('looks up a value, and refuses services that write', async () => {
		await call('executeAction', { action: lookup(sermon), surfaceId: 'x' })
		await until(() => state.variables.lookup_sermon === 'Grace', 'lookup')
		const before = state.fetched.length
		await call('executeAction', { action: lookup({ ...sermon, service: 'create_event' }), surfaceId: 'x' })
		assert.equal(state.fetched.length, before)
	})
	await t.test('a missing permission for attendance is only a warning', async () => {
		await call('updateConfigAndLabel', { config: { ...config, attendance: true }, label: 'ccb' })
		await until(() => state.status?.status === 'unknown_warning', 'warning')
		assert.match(state.status.message, /Attendance: You do not have permission/)
		await until(() => state.variables.next_name === 'Sunday Service', 'events still work')
	})
	await t.test('waits when asked to, keeping what it had', async () => {
		child.send({ mode: 'busy' })
		await call('executeAction', { action: { ...lookup({}), actionId: 'refresh' }, surfaceId: 'x' })
		await until(() => state.status?.status === 'connection_failure', 'busy')
		assert.equal(state.variables.next_name, 'Sunday Service')
		child.send({ mode: 'ok' })
		await until(() => state.status?.status === 'unknown_warning', 'recovers by itself')
	})
	await t.test('wrong password', async () => {
		child.send({ mode: 'login' })
		await call('updateConfigAndLabel', { config, label: 'ccb' })
		await until(() => state.status?.status === 'authentication_failure', 'status')
		assert.ok(!JSON.stringify(state.logs).includes('pass:word'))
	})
	await call('destroy', {})
})
