import { useEffect } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'

import { supabase } from '@/lib/supabase'
import { useAuth } from '@/features/auth/hooks/useAuth'
import type { Database } from '@/types/database'

export function useBorrowRequests() {
  const { user, profile } = useAuth()
  const queryClient = useQueryClient()
  const query = useQuery({
    queryKey: ['borrowings', 'visible', user?.id, profile?.role],
    enabled: !!user && !!profile,
    queryFn: async () => {
      if (!user || !profile) return []
      let requests
      if (profile.role === 'Lender') {
        const { data: equipment, error: equipmentError } = await supabase
          .from('equipment')
          .select('id')
          .eq('owner_id', user.id)
        if (equipmentError) throw equipmentError
        const equipmentIds = (equipment ?? []).map((item) => item.id)
        const [incomingResult, borrowingResult] = await Promise.all([
          equipmentIds.length
            ? supabase
              .from('borrowing_requests')
              .select('*')
              .in('equipment_id', equipmentIds)
            : Promise.resolve({ data: [], error: null }),
          supabase
            .from('borrowing_requests')
            .select('*')
            .eq('borrower_id', user.id),
        ])
        if (incomingResult.error) throw incomingResult.error
        if (borrowingResult.error) throw borrowingResult.error
        requests = [...new Map(
          [...(incomingResult.data ?? []), ...(borrowingResult.data ?? [])]
            .map((request) => [request.id, request]),
        ).values()].sort((first, second) =>
          second.requested_at.localeCompare(first.requested_at),
        )
      } else {
        let query = supabase.from('borrowing_requests').select('*').order('requested_at', { ascending: false })
        if (profile.role !== 'Admin') query = query.eq('borrower_id', user.id)
        const { data, error } = await query
        if (error) throw error
        requests = data
      }

      const requestRows = requests ?? []
      const equipmentIds = [...new Set(requestRows.map((request) => request.equipment_id))]
      const profileIds = [...new Set(requestRows.map((request) => request.borrower_id))]
      const requestIds = requestRows.map((request) => request.id)
      const [equipmentResult, profilesResult] = await Promise.all([
        equipmentIds.length
          ? supabase.from('equipment').select('id, name, owner_id').in('id', equipmentIds)
          : Promise.resolve({ data: [], error: null }),
        profileIds.length
          ? supabase.from('profiles').select('id, full_name').in('id', profileIds)
          : Promise.resolve({ data: [], error: null }),
      ])
      const extensionsResult = requestIds.length
        ? await supabase
          .from('rental_extensions')
          .select('*')
          .in('borrowing_request_id', requestIds)
          .order('created_at', { ascending: false })
        : null
      if (equipmentResult.error) throw equipmentResult.error
      if (profilesResult.error) throw profilesResult.error
      if (extensionsResult?.error) throw extensionsResult.error
      const equipmentNames = new Map((equipmentResult.data ?? []).map((item) => [item.id, item.name]))
      const equipmentOwners = new Map((equipmentResult.data ?? []).map((item) => [item.id, item.owner_id]))
      const borrowerNames = new Map((profilesResult.data ?? []).map((profileRow) => [profileRow.id, profileRow.full_name]))
      const extensionsByRequest = new Map<string, Database['public']['Tables']['rental_extensions']['Row'][]>()
      for (const extension of extensionsResult?.data ?? []) {
        const extensions = extensionsByRequest.get(extension.borrowing_request_id) ?? []
        extensions.push(extension)
        extensionsByRequest.set(extension.borrowing_request_id, extensions)
      }
      return requestRows.map((request) => ({
        ...request,
        equipment_name: equipmentNames.get(request.equipment_id) ?? request.equipment_id,
        equipment_owner_id: equipmentOwners.get(request.equipment_id) ?? request.lender_id ?? null,
        borrower_name: borrowerNames.get(request.borrower_id) ?? request.borrower_id,
        viewer_is_lender: request.lender_id === user.id,
        extensions: extensionsByRequest.get(request.id) ?? [],
      }))
    },
  })

  useEffect(() => {
    if (!user) return
    const channel = supabase
      .channel(`rental-updates-${user.id}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'borrowing_requests' }, () => {
        void queryClient.invalidateQueries({ queryKey: ['borrowings'] })
        void queryClient.invalidateQueries({ queryKey: ['dashboard'] })
        void queryClient.invalidateQueries({ queryKey: ['equipment'] })
      })
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [queryClient, user])

  return query
}
