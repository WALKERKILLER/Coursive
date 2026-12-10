import assert from 'node:assert/strict';
import { test } from 'node:test';
import { ChannelError, PROBE, SUMS, channelName, marker, notes, plan, source, sums } from './release-latest.mjs';

const rel = (tag, extra = {}) => ({ tag_name: tag, draft: false, prerelease: tag.includes('-'), published_at: '2026-12-10T09:59:14Z', html_url: `https://example.test/${tag}`, assets: [], body: '', ...extra });
const asset = (name, digest = `sha256:${name.length.toString(16).padStart(64, '0')}`) => ({ name, size: 10, digest });

test('the channel follows the newest stable release, else the newest pre-release', () => {
  assert.equal(source([rel('v0.1.0-beta.9'), rel('v0.1.0-beta.10'), rel('latest', { prerelease: true })]).tag_name, 'v0.1.0-beta.10');
  assert.equal(source([rel('v0.1.0'), rel('v0.2.0-beta.1'), rel('v0.1.0-beta.10')]).tag_name, 'v0.1.0');
  assert.equal(source([rel('v0.2.0-beta.1', { draft: true }), rel('v0.1.0-beta.2')]).tag_name, 'v0.1.0-beta.2');
  assert.equal(source([rel('latest')]), null);
});

test('package names lose their version; other files are not carried', () => {
  assert.equal(channelName('coursive-0.1.0-beta.15-windows-x64-setup.exe', '0.1.0-beta.15'), 'coursive-windows-x64-setup.exe');
  assert.equal(channelName('coursive-0.1.0-beta.15-linux-x64.pkg.tar.zst', '0.1.0-beta.15'), 'coursive-linux-x64.pkg.tar.zst');
  assert.equal(channelName('coursive-0.1.0-beta.1-android-arm64-v8a.apk', '0.1.0-beta.15'), null);
  assert.equal(channelName(PROBE, '0.1.0'), null);
});

test('the notes carry a marker the next run reads back', () => {
  const src = rel('v0.1.0-beta.15');
  assert.deepEqual(marker(notes(src)), { tag: 'v0.1.0-beta.15', published: src.published_at, prerelease: true, url: src.html_url });
  assert.equal(marker('hand-written notes'), null);
});

test('a plan copies changed packages and removes files the source no longer has', () => {
  const src = rel('v0.1.0-beta.16', { assets: [asset('coursive-0.1.0-beta.16-macos-universal.dmg', 'sha256:' + 'a'.repeat(64)), asset('coursive-0.1.0-beta.16-android-arm64-v8a.apk', 'sha256:' + 'b'.repeat(64)), asset(PROBE)] });
  const alias = rel('latest', { prerelease: true, body: notes(rel('v0.1.0-beta.15')), assets: [
    asset('coursive-macos-universal.dmg', 'sha256:' + 'a'.repeat(64)), asset('coursive-android-x86_64.apk'), asset(PROBE), asset(SUMS),
  ] });
  const p = plan(src, alias);
  assert.deepEqual(p.files.map((f) => f.name), ['coursive-macos-universal.dmg', 'coursive-android-arm64-v8a.apk']);
  assert.deepEqual(p.copy.map((f) => f.name), ['coursive-android-arm64-v8a.apk']);
  assert.deepEqual(p.remove, ['coursive-android-x86_64.apk']);
  assert.equal(p.current, 'v0.1.0-beta.15');
});

test('the channel never moves back and leaves a release it did not make alone', () => {
  const src = rel('v0.1.0-beta.15', { assets: [asset('coursive-0.1.0-beta.15-linux-x64.AppImage')] });
  assert.throws(() => plan(src, rel('latest', { prerelease: true, body: notes(rel('v0.1.0-beta.16')) })), /newer than/);
  assert.throws(() => plan(src, rel('latest', { prerelease: true, body: 'by hand' })), ChannelError);
  assert.throws(() => plan(src, rel('latest', { prerelease: false, body: notes(rel('v0.1.0-beta.14')) })), /not a pre-release/);
  assert.throws(() => plan(rel('v0.1.0-beta.15'), null), /no packages/);
  assert.equal(plan(src, null).copy.length, 1);
});

test('checksums are sorted, one line per file', () => {
  assert.equal(sums(new Map([['b.apk', '2'], ['a.dmg', '1']])), '1  a.dmg\n2  b.apk\n');
});
