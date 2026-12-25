import assert from 'node:assert/strict'
import { test } from 'node:test'
import { LineReader, clock, feedbackTests, statusText, variableDefinitions, variableValues } from '../src/protocol.js'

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
