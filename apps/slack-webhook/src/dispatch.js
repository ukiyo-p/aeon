export const SLACK_MESSAGE_EVENT_TYPE = "slack-message";

// Shapes the repository_dispatch body messages.yml already understands:
// event_type "slack-message" with the text in client_payload.message.
export function buildSlackRepositoryDispatch(event = {}, eventId = "") {
  const clientPayload = { message: String(event.text || "").trim() };
  if (event.user) clientPayload.slack_user = event.user;
  if (event.channel) clientPayload.slack_channel = event.channel;
  if (event.ts) clientPayload.slack_ts = event.ts;
  if (eventId) clientPayload.slack_event_id = eventId;
  return { event_type: SLACK_MESSAGE_EVENT_TYPE, client_payload: clientPayload };
}