import assert from 'node:assert/strict'
import test from 'node:test'
import { buildSlackRepositoryDispatch, SLACK_MESSAGE_EVENT_TYPE } from '../src/dispatch.js'

test('uses the slack-message event type messages.yml listens for', () => {
  assert.equal(SLACK_MESSAGE_EVENT_TYPE, 'slack-message')
})

test('builds a repository_dispatch with the trimmed mention text', () => {
  const result = buildSlackRepositoryDispatch({
    text: '  <@U1> run skill health  ',
    user: 'U1',
    channel: 'C1',
    ts: '1700000000.000100',
  }, 'Ev1')

  assert.deepEqual(result, {
    event_type: 'slack-message',
    client_payload: {
      message: '<@U1> run skill health',
      slack_user: 'U1',
      slack_channel: 'C1',
      slack_ts: '1700000000.000100',
      slack_event_id: 'Ev1',
    },
  })
})

test('omits metadata that Slack did not send', () => {
  const result = buildSlackRepositoryDispatch({ text: 'hello' })

  assert.deepEqual(result, {
    event_type: 'slack-message',
    client_payload: { message: 'hello' },
  })
})

test('always emits message as a string', () => {
  assert.equal(buildSlackRepositoryDispatch({}).client_payload.message, '')
  assert.equal(buildSlackRepositoryDispatch({ text: 42 }).client_payload.message, '42')
})