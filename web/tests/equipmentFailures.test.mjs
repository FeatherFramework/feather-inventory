import assert from 'node:assert/strict';
import {equipmentFailureMessage} from '../src/equipmentPresentation.js';

for (const code of ['equipment_preview_changed', 'equipment_option_unavailable', 'equipment_panel_expired_reopen']) {
  assert.equal(equipmentFailureMessage({error:{code}}), 'ui_equipment_changed');
}
for (const code of ['equipment_rate_limited', 'equipment_action_in_flight']) {
  assert.equal(equipmentFailureMessage({error:{code}}), 'ui_equipment_wait');
}
for (const code of ['equipment_commit_uncertain_no_retry', 'equipment_completion_timeout_no_retry', 'equipment_restore_not_settled_no_retry', 'unknown']) {
  assert.equal(equipmentFailureMessage({error:{code}}), 'ui_equipment_uncertain');
}
assert.equal(equipmentFailureMessage(), 'ui_equipment_uncertain');
