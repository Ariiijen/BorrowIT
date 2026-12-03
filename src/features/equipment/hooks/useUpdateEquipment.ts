import { useMutation, useQueryClient } from '@tanstack/react-query'

import { useAuth } from '@/features/auth/hooks/useAuth'
import { supabase } from '@/lib/supabase'

type UpdateEquipmentInput = {
  id: string
  name: string
  description: string
  category: string
  condition: 'New' | 'Good' | 'Fair' | 'Damaged'
  totalStock: number
  terms: string
  usageInstructions: string
  imageUrl: string
  imageFile?: File
  isAvailableForLending: boolean
}

export function useUpdateEquipment() {
  const queryClient = useQueryClient()
  const { user } = useAuth()

  return useMutation({
    mutationFn: async (input: UpdateEquipmentInput) => {
      if (!user) throw new Error('You must be signed in to edit equipment.')

      let imageUrl = input.imageUrl.trim()
      let uploadedImagePath: string | null = null
      if (input.imageFile) {
        if (!input.imageFile.type.startsWith('image/')) {
          throw new Error('Only image files can be attached.')
        }
        if (input.imageFile.size > 10 * 1024 * 1024) {
          throw new Error('The image must be 10 MB or smaller.')
        }

        const extension = input.imageFile.name.split('.').pop()?.toLowerCase() || 'jpg'
        uploadedImagePath = `${user.id}/${crypto.randomUUID()}.${extension}`
        const { error: uploadError } = await supabase.storage
          .from('equipment-images')
          .upload(uploadedImagePath, input.imageFile, {
            upsert: false,
            contentType: input.imageFile.type,
          })
        if (uploadError) throw uploadError
        imageUrl = supabase.storage.from('equipment-images').getPublicUrl(uploadedImagePath).data.publicUrl
      }

      const { error } = await supabase.rpc('update_lender_equipment', {
        p_equipment_id: input.id,
        p_name: input.name,
        p_description: input.description,
        p_category: input.category,
        p_condition: input.condition,
        p_total_stock: input.totalStock,
        p_terms: input.terms || null,
        p_usage_instructions: input.usageInstructions || null,
        p_image_url: imageUrl || null,
        p_is_available_for_lending: input.isAvailableForLending,
      })

      if (error) {
        if (uploadedImagePath) {
          const { error: cleanupError } = await supabase.storage
            .from('equipment-images')
            .remove([uploadedImagePath])
          if (cleanupError) console.error('Failed to clean up unused equipment image', cleanupError)
        }
        throw error
      }
    },
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: ['equipment'] })
      void queryClient.invalidateQueries({ queryKey: ['lendings'] })
      void queryClient.invalidateQueries({ queryKey: ['dashboard'] })
    },
  })
}
