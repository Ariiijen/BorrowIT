import { CalendarDays, PackageCheck } from 'lucide-react'
import { Link } from 'react-router-dom'

import { PageHeader } from '@/components/shared/PageHeader'
import { useAuth } from '@/features/auth/hooks/useAuth'
import { useBorrowRequests } from '@/features/borrowing/hooks/useBorrowRequests'
import { useMyBorrowings } from '@/features/borrowing/hooks/useMyBorrowings'
import { Skeleton } from '@/components/ui/Skeleton'

export function FacultyDashboard() {
  const { profile, user } = useAuth()
  const requests = useBorrowRequests()
  const borrowings = useMyBorrowings()
  const ownRequests = requests.data?.filter((request) => request.borrower_id === user?.id) ?? []
  const reservationGroups = new Set(
    ownRequests
      .filter((request) => request.reservation_group_id)
      .map((request) => request.reservation_group_id),
  )
  const stats = [
    { label: 'Course reservations', value: reservationGroups.size, icon: CalendarDays },
    { label: 'Active loans', value: borrowings.data?.filter((request) => request.status === 'Borrowed').length ?? 0, icon: PackageCheck },
  ]
  const isLoading = requests.isLoading || borrowings.isLoading
  const error = requests.error || borrowings.error

  return (
    <div className="space-y-8">
      <PageHeader
        eyebrow={`${profile?.role ?? 'Faculty'} workspace`}
        title="Faculty dashboard"
        description="Manage course equipment reservations and personal borrowing."
        actions={<Link to="/faculty/reservations" className="inline-flex h-10 items-center justify-center rounded-lg bg-pink-700 px-4 text-sm font-semibold text-white hover:bg-pink-800">Reserve course equipment</Link>}
      />
      {error && <p role="alert" className="rounded-lg border border-red-200 bg-red-50 p-3 text-sm text-red-700">Faculty dashboard data could not be loaded: {error.message}</p>}
      <div className="grid gap-3 sm:grid-cols-2">
        {stats.map(({ label, value, icon: Icon }) => (
          <div key={label} className="rounded-xl border border-zinc-200 bg-white p-5 dark:border-zinc-800 dark:bg-zinc-900">
            <div className="flex items-center justify-between">
              <p className="text-sm text-zinc-600 dark:text-zinc-400">{label}</p>
              <Icon size={18} className="text-zinc-500 dark:text-zinc-400" />
            </div>
            <p className="mt-4 text-3xl font-semibold">{isLoading ? <Skeleton className="h-8 w-12" /> : value}</p>
          </div>
        ))}
      </div>
      <section className="grid gap-4">
        <Link to="/faculty/reservations" className="rounded-xl border border-zinc-200 bg-white p-5 transition-colors hover:border-pink-300 dark:border-zinc-800 dark:bg-zinc-900 dark:hover:border-pink-900">
          <h2 className="font-semibold">Course and department reservations</h2>
          <p className="mt-2 text-sm text-zinc-600 dark:text-zinc-400">Select multiple approved items for one teaching period. Each lender reviews their own item. Maximum period: 30 days.</p>
        </Link>
      </section>
    </div>
  )
}
