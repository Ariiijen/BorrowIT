import { useMemo, useState } from 'react'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { CalendarDays, Search } from 'lucide-react'
import { useSearchParams } from 'react-router-dom'
import { toast } from 'sonner'

import { PageHeader } from '@/components/shared/PageHeader'
import { useAuth } from '@/features/auth/hooks/useAuth'
import { useEquipment } from '@/features/equipment/hooks/useEquipment'
import { supabase } from '@/lib/supabase'

const FACULTY_MAX_LOAN_DAYS = 30
const MAX_RESERVATION_ITEMS = 20

function localDateString(date: Date) {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`
}

function daysBetween(start: string, end: string) {
  const [startYear, startMonth, startDay] = start.split('-').map(Number)
  const [endYear, endMonth, endDay] = end.split('-').map(Number)
  return (Date.UTC(endYear, endMonth - 1, endDay) - Date.UTC(startYear, startMonth - 1, startDay)) / 86_400_000
}

export function FacultyReservationPage() {
  const { user } = useAuth()
  const queryClient = useQueryClient()
  const [searchParams] = useSearchParams()
  const initialEquipmentId = searchParams.get('equipment')
  const [selectedIds, setSelectedIds] = useState<string[]>(initialEquipmentId ? [initialEquipmentId] : [])
  const [courseName, setCourseName] = useState('')
  const [department, setDepartment] = useState('')
  const [searchTerm, setSearchTerm] = useState('')
  const today = useMemo(() => localDateString(new Date()), [])
  const tomorrow = useMemo(() => {
    const date = new Date()
    date.setDate(date.getDate() + 1)
    return localDateString(date)
  }, [])
  const [startDate, setStartDate] = useState(today)
  const [endDate, setEndDate] = useState(tomorrow)
  const [notes, setNotes] = useState('')
  const { data: equipment = [], isLoading, error } = useEquipment()

  const availableEquipment = equipment.filter((item) =>
    item.owner_id !== user?.id
    && item.review_status === 'Approved'
    && item.is_available_for_lending
    && item.total_stock > 0
    && `${item.name} ${item.category} ${item.description ?? ''}`.toLowerCase().includes(searchTerm.toLowerCase()),
  )

  const createReservation = useMutation({
    mutationFn: async () => {
      if (!user) throw new Error('You must be signed in to reserve equipment.')
      if (selectedIds.length < 1 || selectedIds.length > MAX_RESERVATION_ITEMS) {
        throw new Error(`Select between 1 and ${MAX_RESERVATION_ITEMS} items.`)
      }
      if (courseName.trim().length < 2 || department.trim().length < 2) {
        throw new Error('Enter both a course name and department.')
      }
      if (!startDate || !endDate || startDate < today || endDate < startDate) {
        throw new Error('Choose a valid reservation period.')
      }
      if (daysBetween(startDate, endDate) > FACULTY_MAX_LOAN_DAYS) {
        throw new Error(`Faculty reservations are limited to ${FACULTY_MAX_LOAN_DAYS} days.`)
      }
      if (notes.length > 1000) throw new Error('Notes cannot exceed 1000 characters.')

      const { data, error: requestError } = await supabase.rpc('create_faculty_reservation', {
        p_equipment_ids: selectedIds,
        p_start_date: startDate,
        p_end_date: endDate,
        p_course_name: courseName.trim(),
        p_department: department.trim(),
        p_notes: notes.trim() || null,
      })
      if (requestError) throw requestError
      return data
    },
    onSuccess: async () => {
      toast.success('Course reservation submitted. Each item owner will review their request.')
      setSelectedIds([])
      setNotes('')
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['borrowings'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard'] }),
        queryClient.invalidateQueries({ queryKey: ['equipment'] }),
      ])
    },
    onError: (requestError: Error) => toast.error(requestError.message),
  })

  function toggleEquipment(id: string) {
    setSelectedIds((current) => {
      if (current.includes(id)) return current.filter((selectedId) => selectedId !== id)
      if (current.length >= MAX_RESERVATION_ITEMS) {
        toast.error(`You can include up to ${MAX_RESERVATION_ITEMS} items in one course reservation.`)
        return current
      }
      return [...current, id]
    })
  }

  return (
    <div className="space-y-8">
      <PageHeader
        eyebrow="Faculty workspace"
        title="Course equipment reservation"
        description={`Reserve up to ${MAX_RESERVATION_ITEMS} items for a course or department. Each item's lender reviews that item separately; reservations can be up to ${FACULTY_MAX_LOAN_DAYS} days.`}
      />

      <section className="grid gap-6 lg:grid-cols-[minmax(280px,360px)_1fr]">
        <form
          className="h-fit space-y-4 rounded-xl border border-zinc-200 bg-white p-5 dark:border-zinc-800 dark:bg-zinc-900"
          onSubmit={(event) => {
            event.preventDefault()
            createReservation.mutate()
          }}
        >
          <h2 className="font-semibold">Course details</h2>
          <label className="block space-y-1.5 text-sm font-medium">
            Course name
            <input required minLength={2} maxLength={120} value={courseName} onChange={(event) => setCourseName(event.target.value)} className="h-10 w-full rounded-lg border border-zinc-300 bg-white px-3 text-sm dark:border-zinc-700 dark:bg-zinc-950" />
          </label>
          <label className="block space-y-1.5 text-sm font-medium">
            Department
            <input required minLength={2} maxLength={120} value={department} onChange={(event) => setDepartment(event.target.value)} className="h-10 w-full rounded-lg border border-zinc-300 bg-white px-3 text-sm dark:border-zinc-700 dark:bg-zinc-950" />
          </label>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-1 xl:grid-cols-2">
            <label className="space-y-1.5 text-sm font-medium">
              Start date
              <span className="relative block">
                <CalendarDays className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2 text-zinc-400" size={16} />
                <input type="date" min={today} required value={startDate} onChange={(event) => { setStartDate(event.target.value); if (endDate < event.target.value) setEndDate(event.target.value) }} className="h-10 w-full rounded-lg border border-zinc-300 bg-white pl-9 pr-2 text-sm dark:border-zinc-700 dark:bg-zinc-950" />
              </span>
            </label>
            <label className="space-y-1.5 text-sm font-medium">
              Return date
              <span className="relative block">
                <CalendarDays className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2 text-zinc-400" size={16} />
                <input type="date" min={startDate || today} required value={endDate} onChange={(event) => setEndDate(event.target.value)} className="h-10 w-full rounded-lg border border-zinc-300 bg-white pl-9 pr-2 text-sm dark:border-zinc-700 dark:bg-zinc-950" />
              </span>
            </label>
          </div>
          <label className="block space-y-1.5 text-sm font-medium">
            Notes <span className="font-normal text-zinc-500">(optional)</span>
            <textarea maxLength={1000} rows={3} value={notes} onChange={(event) => setNotes(event.target.value)} className="w-full rounded-lg border border-zinc-300 bg-white px-3 py-2 text-sm dark:border-zinc-700 dark:bg-zinc-950" />
          </label>
          <p className="text-xs text-zinc-500">{selectedIds.length} of {MAX_RESERVATION_ITEMS} items selected. A reservation is submitted only if every selected item is available.</p>
          <button type="submit" disabled={createReservation.isPending || selectedIds.length === 0} className="h-11 w-full rounded-lg bg-pink-700 px-4 text-sm font-semibold text-white hover:bg-pink-800 disabled:cursor-not-allowed disabled:opacity-50">
            {createReservation.isPending ? 'Submitting...' : 'Submit course reservation'}
          </button>
        </form>

        <section className="space-y-4">
          <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
            <div>
              <h2 className="font-semibold">Choose equipment</h2>
              <p className="mt-1 text-sm text-zinc-500">Each item is sent to its own lender for approval.</p>
            </div>
            <label className="relative block w-full sm:w-72">
              <span className="sr-only">Search equipment</span>
              <Search size={16} className="absolute left-3 top-1/2 -translate-y-1/2 text-zinc-400" />
              <input type="search" value={searchTerm} onChange={(event) => setSearchTerm(event.target.value)} placeholder="Search equipment" className="h-10 w-full rounded-lg border border-zinc-200 bg-white pl-9 pr-3 text-sm dark:border-zinc-700 dark:bg-zinc-900" />
            </label>
          </div>
          {error && <p role="alert" className="rounded-lg border border-red-200 bg-red-50 p-4 text-sm text-red-700">Could not load equipment: {error.message}</p>}
          {isLoading ? (
            <p className="rounded-xl border border-dashed border-zinc-300 p-8 text-center text-sm text-zinc-500">Loading equipment...</p>
          ) : availableEquipment.length === 0 ? (
            <p className="rounded-xl border border-dashed border-zinc-300 p-8 text-center text-sm text-zinc-500">No approved equipment is available for reservation.</p>
          ) : (
            <div className="grid gap-3 sm:grid-cols-2">
              {availableEquipment.map((item) => {
                const selected = selectedIds.includes(item.id)
                return (
                  <label key={item.id} className={`flex cursor-pointer gap-3 rounded-xl border p-4 transition-colors ${selected ? 'border-pink-500 bg-pink-50 dark:border-pink-800 dark:bg-pink-950/20' : 'border-zinc-200 bg-white dark:border-zinc-800 dark:bg-zinc-900'}`}>
                    <input type="checkbox" checked={selected} onChange={() => toggleEquipment(item.id)} className="mt-1 h-4 w-4 accent-pink-700" />
                    <span className="min-w-0">
                      <span className="block font-semibold">{item.name}</span>
                      <span className="mt-1 block text-xs text-zinc-500">{item.category} · {item.available_stock}/{item.total_stock} currently available</span>
                      <span className="mt-1 block text-xs text-zinc-500">Owner: {item.owner_name || (item.owner_type === 'School' ? 'USTP Equipment Office' : 'Campus member')}</span>
                    </span>
                  </label>
                )
              })}
            </div>
          )}
        </section>
      </section>
    </div>
  )
}
