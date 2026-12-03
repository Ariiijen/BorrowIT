import { useState, type FormEvent } from 'react'
import { X } from 'lucide-react'
import { toast } from 'sonner'

import { useUpdateEquipment } from '@/features/equipment/hooks/useUpdateEquipment'
import type { Database } from '@/types/database'

type Equipment = Database['public']['Tables']['equipment']['Row']

export function EditEquipmentModal({
  equipment,
  onClose,
}: {
  equipment: Equipment
  onClose: () => void
}) {
  const [condition, setCondition] = useState(equipment.condition)
  const [isAvailableForLending, setIsAvailableForLending] = useState(equipment.is_available_for_lending)
  const [imageFile, setImageFile] = useState<File>()
  const { mutate, isPending } = useUpdateEquipment()

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const formData = new FormData(event.currentTarget)
    mutate({
      id: equipment.id,
      name: String(formData.get('name') ?? ''),
      description: String(formData.get('description') ?? ''),
      category: String(formData.get('category') ?? ''),
      condition,
      totalStock: Number(formData.get('totalStock')),
      terms: String(formData.get('terms') ?? ''),
      usageInstructions: String(formData.get('usageInstructions') ?? ''),
      imageUrl: String(formData.get('imageUrl') ?? ''),
      imageFile,
      isAvailableForLending,
    }, {
      onSuccess: () => {
        toast.success('Equipment updated.')
        onClose()
      },
      onError: (error: Error) => toast.error(error.message || 'Could not update equipment.'),
    })
  }

  const inputClass = 'w-full rounded-lg border border-zinc-300 bg-white px-3 py-2 text-sm dark:border-zinc-700 dark:bg-zinc-900'

  return (
    <div className="fixed inset-0 z-[70] flex items-center justify-center bg-black/50 p-4 backdrop-blur-sm" role="dialog" aria-modal="true" aria-labelledby="edit-equipment-title">
      <form onSubmit={submit} className="max-h-[90vh] w-full max-w-2xl space-y-4 overflow-y-auto rounded-2xl bg-white p-5 shadow-2xl dark:bg-zinc-950 sm:p-6">
        <div className="flex items-start justify-between gap-4">
          <div>
            <h2 id="edit-equipment-title" className="text-lg font-semibold">Edit equipment</h2>
            <p className="mt-1 text-sm text-zinc-500">Update the listing details, stock, photo, and request availability.</p>
          </div>
          <button type="button" onClick={onClose} className="flex h-9 w-9 items-center justify-center rounded-lg hover:bg-zinc-100 dark:hover:bg-zinc-800" aria-label="Close edit equipment form">
            <X size={18} />
          </button>
        </div>

        <div className="grid gap-4 sm:grid-cols-2">
          <label className="space-y-1.5 text-sm font-medium">
            Equipment name
            <input name="name" required minLength={2} defaultValue={equipment.name} className={inputClass} />
          </label>
          <label className="space-y-1.5 text-sm font-medium">
            Category
            <input name="category" required minLength={2} defaultValue={equipment.category} className={inputClass} />
          </label>
          <label className="space-y-1.5 text-sm font-medium">
            Condition
            <select value={condition} onChange={(event) => setCondition(event.target.value as typeof condition)} className={inputClass}>
              <option value="New">New</option>
              <option value="Good">Good</option>
              <option value="Fair">Fair</option>
              <option value="Damaged">Damaged</option>
            </select>
          </label>
          <label className="space-y-1.5 text-sm font-medium">
            Total units
            <input name="totalStock" type="number" min={1} required defaultValue={equipment.total_stock} className={inputClass} />
          </label>
        </div>

        <label className="block space-y-1.5 text-sm font-medium">
          Description
          <textarea name="description" required minLength={10} rows={3} defaultValue={equipment.description ?? ''} className={inputClass} />
        </label>
        <div className="grid gap-4 sm:grid-cols-2">
          <label className="space-y-1.5 text-sm font-medium">
            Borrowing terms
            <textarea name="terms" rows={3} defaultValue={equipment.terms ?? ''} className={inputClass} />
          </label>
          <label className="space-y-1.5 text-sm font-medium">
            Usage instructions
            <textarea name="usageInstructions" rows={3} defaultValue={equipment.usage_instructions ?? ''} className={inputClass} />
          </label>
        </div>
        <label className="block space-y-1.5 text-sm font-medium">
          Image URL
          <input name="imageUrl" type="url" defaultValue={equipment.image_url ?? ''} className={inputClass} />
        </label>
        <label className="block space-y-1.5 text-sm font-medium">
          Or upload a replacement photo
          <input type="file" accept="image/*" onChange={(event) => setImageFile(event.target.files?.[0])} className="block w-full text-sm text-zinc-600 file:mr-3 file:rounded-md file:border-0 file:bg-pink-700 file:px-3 file:py-2 file:text-sm file:font-semibold file:text-white" />
        </label>
        <label className="flex items-center gap-3 rounded-lg border border-zinc-200 p-3 text-sm dark:border-zinc-800">
          <input type="checkbox" checked={isAvailableForLending} onChange={(event) => setIsAvailableForLending(event.target.checked)} className="h-4 w-4 accent-pink-700" />
          <span>
            <span className="block font-medium">Accept new borrowing requests</span>
            <span className="text-xs text-zinc-500">Turn this off temporarily without removing existing rentals.</span>
          </span>
        </label>

        <div className="flex justify-end gap-2 border-t border-zinc-200 pt-4 dark:border-zinc-800">
          <button type="button" onClick={onClose} className="min-h-10 rounded-lg border px-4 text-sm">Cancel</button>
          <button type="submit" disabled={isPending} className="min-h-10 rounded-lg bg-pink-700 px-4 text-sm font-semibold text-white disabled:opacity-50">
            {isPending ? 'Saving...' : 'Save changes'}
          </button>
        </div>
      </form>
    </div>
  )
}
