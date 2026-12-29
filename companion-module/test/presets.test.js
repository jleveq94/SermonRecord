import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { test } from 'node:test'
import { logo, recordKey, stopKey } from '../src/logo.js'

test('the logo is a PNG the size of a button below its top bar', () => {
	const png = Buffer.from(logo, 'base64')
	assert.equal(png.subarray(1, 4).toString(), 'PNG')
	assert.deepEqual([png.readUInt32BE(16), png.readUInt32BE(20)], [72, 58])
})

test('the record and stop pictures fill a button without a top bar', () => {
	for (const picture of [recordKey, stopKey]) {
		const png = Buffer.from(picture, 'base64')
		assert.equal(png.subarray(1, 4).toString(), 'PNG')
		assert.deepEqual([png.readUInt32BE(16), png.readUInt32BE(20)], [72, 72])
	}
})

test('the help page finds its logo', async () => {
	const help = await readFile(new URL('../companion/HELP.md', import.meta.url), 'utf8')
	const [, file] = help.match(/!\[.*?\]\((.*?)\)/)
	assert.ok((await readFile(new URL(`../companion/${file}`, import.meta.url))).length > 0)
})
