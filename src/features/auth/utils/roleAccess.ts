import type { UserRole } from '@/types'

export function canManageLending(role: UserRole | null | undefined) {
  return role === 'Lender'
}
