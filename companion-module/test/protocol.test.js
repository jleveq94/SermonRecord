import assert from 'node:assert/strict'
import { test } from 'node:test'
import { LineReader, clock, feedbackTests, sourceChoices, statusText, variableDefinitions, variableValues } from '../src/protocol.js'

test('lines survive being split anywhere, even inside a character', () => {
	const reader = new LineReader()
	const bytes = Buffer.from('{"title":"Fé"}\n{"a":1}\n{"b"')
	const lines = [...bytes].flatMap((byte) => reader.push(Buffer.from([byte])))
	assert.deepEqual(lines, ['{"title":"Fé"}', '{"a":1}'])
	assert.deepEqual(reader.push(Buffer.from(':2}\n')), ['{"b":2}'])
})

test('clock', () => {
	assert.equal(clock(undefined), '')
	assert.equal(clock(65), '1:05')
	assert.equal(clock(3725), '1:02:05')
})

test('every variable has a value, connected or not', () => {
	const ids = variableDefinitions.map((v) => v.variableId).sort()
	assert.deepEqual(Object.keys(variableValues(null)).sort(), ids)
	assert.equal(variableValues(null).status, 'Offline')
	assert.equal(variableValues({ recording: true, elapsedSeconds: 61 }).elapsed, '1:01')
})

test('feedbacks', () => {
	assert.equal(feedbackTests.recording(null), false)
	assert.equal(feedbackTests.no_video(null), false)
	assert.equal(feedbackTests.no_video({ videoOK: false }), true)
	assert.equal(feedbackTests.ending_soon({ recording: true, remainingSeconds: 200 }, 5), true)
	assert.equal(feedbackTests.ending_soon({ recording: true }, 5), false)
	assert.equal(statusText({ recording: true, waitingForVideo: true }), 'Waiting for video')
})

test('pictures', () => {
	const state = { layout: 'pip', mainSource: 2, insetSource: 1, sources: [{ name: 'Camera', ok: true }, { name: 'Slides', ok: false }] }
	const values = variableValues(state)
	assert.deepEqual([values.layout, values.main_source, values.inset_source], ['Picture in picture', 'Slides', 'Camera'])
	assert.equal(feedbackTests.main_source(state, '2'), true)
	assert.equal(feedbackTests.source_down(state, 2), true)
	assert.equal(feedbackTests.source_down(state, 4), false)
	assert.equal(sourceChoices(state)[1].label, '2: Slides')
	assert.equal(sourceChoices(null)[3].label, 'Source 4')
	assert.equal(variableValues({ layout: 'single', mainSource: 1, insetSource: 0 }).inset_source, '')
})

test('sound', () => {
	const values = variableValues({ soundLevel: 3, soundMuted: true })
	assert.deepEqual([values.sound_level, values.sound_muted], ['+3 dB', 'Yes'])
	assert.equal(variableValues({ soundLevel: -2 }).sound_level, '-2 dB')
	assert.equal(variableValues({}).sound_level, '', 'an older app sends no level')
	assert.equal(feedbackTests.muted({ soundMuted: true }), true)
	assert.equal(feedbackTests.muted({}), false)
	assert.equal(feedbackTests.muted(null), false)
})
