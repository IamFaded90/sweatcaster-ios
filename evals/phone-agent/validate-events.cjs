const fs = require('node:fs');
const { EventSchema } = require('@ag-ui/core/schemas');
const events = JSON.parse(fs.readFileSync(process.env.PHONE_AGENT_EVENT_PATH, 'utf8'));
if (!Array.isArray(events) || !events.length) throw Error('Missing real runtime events');
for (const event of events) EventSchema.parse(event);
console.log(`Validated ${events.length} production events against AG-UI 1.0.5`);
