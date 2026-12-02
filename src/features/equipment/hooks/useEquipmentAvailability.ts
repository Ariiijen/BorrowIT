import { useQuery } from '@tanstack/react-query'

import { supabase } from '@/lib/supabase'

export function useEquipmentAvailability(
  equipmentId: string,
  startDate: string,
  endDate: string,
) {
  return useQuery({
    queryKey: ['equipment', 'availability', equipmentId, startDate, endDate],
    enabled: Boolean(equipmentId && startDate && endDate && endDate >= startDate),
    staleTime: 0,
    refetchInterval: 3000,
    refetchIntervalInBackground: true,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_equipment_availability', {
        p_equipment_id: equipmentId,
        p_start_date: startDate,
        p_end_date: endDate,
      })
      if (error) throw error
      return data
    },
  })
}
