import { useEffect, useState, type FormEvent } from 'react'
import { LoaderCircle } from 'lucide-react'
import { toast } from 'sonner'

import { PageHeader } from '@/components/shared/PageHeader'
import { Button } from '@/components/ui/Button'
import { Input } from '@/components/ui/Input'
import { useAuth } from '@/features/auth/hooks/useAuth'
import { auth } from '@/lib/firebase'
import { supabase } from '@/lib/supabase'

export function ProfilePage() {
  const { user, profile, refreshProfile } = useAuth()
  const [fullName, setFullName] = useState('')
  const [contactNumber, setContactNumber] = useState('')
  const [studentNumber, setStudentNumber] = useState('')
  const [employeeNumber, setEmployeeNumber] = useState('')
  const [isSaving, setIsSaving] = useState(false)

  useEffect(() => {
    if (!profile) return
    setFullName(profile.full_name ?? '')
    setContactNumber(profile.contact_number ?? '')
    setStudentNumber(profile.student_number ?? '')
    setEmployeeNumber(profile.employee_number ?? '')
  }, [profile])

  if (!profile) {
    return <p className="text-sm text-zinc-500">Your profile is not available.</p>
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!user) return
    const currentProfile = profile
    if (!currentProfile) return

    const trimmedName = fullName.trim()
    if (!trimmedName) {
      toast.error('Full name is required.')
      return
    }

    setIsSaving(true)
    try {
      const nextStudentNumber = currentProfile.role === 'Faculty'
        ? null
        : studentNumber.trim() || null
      const nextEmployeeNumber = currentProfile.role === 'Faculty' || currentProfile.role === 'Admin'
        ? employeeNumber.trim() || null
        : null

      const { error } = await supabase
        .from('profiles')
        .update({
          full_name: trimmedName,
          contact_number: contactNumber.trim() || null,
          student_number: nextStudentNumber,
          employee_number: nextEmployeeNumber,
          updated_at: new Date().toISOString(),
        })
        .eq('id', user.id)

      if (error) throw error

      if (auth.currentUser) {
        const { updateProfile } = await import('firebase/auth')
        await updateProfile(auth.currentUser, { displayName: trimmedName })
      }

      await refreshProfile()
      toast.success('Profile updated.')
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Unable to update your profile.')
    } finally {
      setIsSaving(false)
    }
  }

  const showsStudentNumber = profile.role === 'Borrower' || profile.role === 'Lender'
  const showsEmployeeNumber = profile.role === 'Faculty' || profile.role === 'Admin'

  return (
    <div className="space-y-8">
      <PageHeader eyebrow="Your account" title="Profile" description="View and update your account information." />

      <form onSubmit={handleSubmit} className="max-w-3xl space-y-6 rounded-xl border border-zinc-200 bg-white p-5 dark:border-zinc-800 dark:bg-zinc-950 sm:p-6">
        <div className="grid gap-5 sm:grid-cols-2">
          <label className="space-y-1.5 text-sm">
            <span className="font-medium">Full name</span>
            <Input value={fullName} onChange={(event) => setFullName(event.target.value)} autoComplete="name" required />
          </label>

          <label className="space-y-1.5 text-sm">
            <span className="font-medium">Email</span>
            <Input value={profile.email} readOnly disabled />
          </label>

          {showsStudentNumber && (
            <label className="space-y-1.5 text-sm">
              <span className="font-medium">Student number</span>
              <Input value={studentNumber} onChange={(event) => setStudentNumber(event.target.value)} required />
            </label>
          )}

          {showsEmployeeNumber && (
            <label className="space-y-1.5 text-sm">
              <span className="font-medium">Employee number</span>
              <Input value={employeeNumber} onChange={(event) => setEmployeeNumber(event.target.value)} />
            </label>
          )}

          <label className="space-y-1.5 text-sm">
            <span className="font-medium">Contact number</span>
            <Input value={contactNumber} onChange={(event) => setContactNumber(event.target.value)} autoComplete="tel" placeholder="+63..." />
          </label>

          <label className="space-y-1.5 text-sm">
            <span className="font-medium">Account role</span>
            <Input value={profile.role} readOnly disabled />
          </label>
        </div>

        <div className="flex flex-wrap items-center justify-between gap-3 border-t border-zinc-200 pt-5 dark:border-zinc-800">
          <p className="text-xs text-zinc-500">
            Activation status: <span className="font-medium text-zinc-700 dark:text-zinc-300">{profile.activation_status}</span>
          </p>
          <Button type="submit" disabled={isSaving}>
            {isSaving && <LoaderCircle size={16} className="animate-spin" />}
            {isSaving ? 'Saving...' : 'Save changes'}
          </Button>
        </div>
      </form>
    </div>
  )
}
