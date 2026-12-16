import { useQuery, useQueryClient } from '@tanstack/react-query'
import { getDemoMetadata, getDemoUsageHistory } from '@/api/http'

export const panelQueryKey = ['demo-panel'] as const
const emptyHistory = { logs: [], archive: [] }

export function usePanelData(operatorId: string, needsHistory: boolean) {
  const query = useQueryClient()
  const metadataKey = [...panelQueryKey, operatorId, 'metadata'] as const
  const historyKey = [...panelQueryKey, operatorId, 'history'] as const
  const metadata = useQuery({ queryKey: metadataKey, queryFn: ({ signal }) => getDemoMetadata(signal) })
  const history = useQuery({
    queryKey: historyKey,
    queryFn: ({ signal }) => getDemoUsageHistory(signal),
    enabled: needsHistory,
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
