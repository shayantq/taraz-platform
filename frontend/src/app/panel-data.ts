import { useQuery, useQueryClient } from '@tanstack/react-query'
import { getDemoMetadata, getDemoUsageHistory } from '@/api/http'
import type { OperatorSession } from '@/api/contract'
import { panelQueryKey, sessionIdentity } from '@/api/permissions'

export { panelQueryKey } from '@/api/permissions'
const emptyHistory = { logs: [], archive: [] }

export function usePanelData(session: OperatorSession, needsHistory: boolean, enabled: boolean) {
  const query = useQueryClient()
  const identity = sessionIdentity(session)
  const scope = session.scope?.orgId
  const metadataKey = [...panelQueryKey, identity, 'metadata'] as const
  const historyKey = [...panelQueryKey, identity, 'history'] as const
  const metadata = useQuery({ queryKey: metadataKey, queryFn: ({ signal }) => getDemoMetadata(signal, scope), enabled })
  const history = useQuery({
    queryKey: historyKey,
    queryFn: ({ signal }) => getDemoUsageHistory(signal, scope),
    enabled: enabled && needsHistory,
  })
  const historyData = needsHistory ? history.data : emptyHistory
  const state = metadata.data && historyData ? { ...metadata.data, ...historyData } : undefined
  const error = metadata.error ?? (needsHistory ? history.error : null)

  async function refresh() {
    await Promise.all([
      query.invalidateQueries({ queryKey: metadataKey, exact: true }, { throwOnError: true }),
      query.invalidateQueries({ queryKey: historyKey, exact: true }, { throwOnError: true }),
    ])
  }

  return { state, error, refresh }
}
