// Public test credentials specified by the phase-2 seed. Issued API keys never use these prefixes.
const prefixes = [
  'tz_sample_support', 'tz_sample_idle', 'tz_sample_product', 'tz_sample_content',
  'tz_sample_data', 'tz_sample_search', 'tz_sample_spike', 'tz_sample_studio',
  'tz_sample_equal', 'tz_sample_inactive', 'tz_sample_revoked', 'tz_sample_expired',
  'tz_sample_expiring', 'tz_sample_second',
]

export function sampleSecret(prefix: string) {
  const index = prefixes.indexOf(prefix)
  return index === -1 ? null : 'taraz-phase2-fixture:' + (index + 1)
}
