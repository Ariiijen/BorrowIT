import { lazy, Suspense, type ReactNode } from 'react'
import { Navigate, Route, Routes } from 'react-router-dom'

import { ProtectedRoute } from '@/components/layout/ProtectedRoute'
import { LoadingSpinner } from '@/components/shared/LoadingSpinner'
import { Skeleton } from '@/components/ui/Skeleton'
import { useAuth } from '@/features/auth/hooks/useAuth'
import { redirectByRole } from '@/features/auth/utils/redirectByRole'
import { LandingPage } from '@/features/landing/pages/LandingPage'

const AppLayout = lazy(() => import('@/components/layout/AppLayout').then((module) => ({ default: module.AppLayout })))
const LoginPage = lazy(() => import('@/features/auth/pages/LoginPage').then((module) => ({ default: module.LoginPage })))
const RegisterPage = lazy(() => import('@/features/auth/pages/RegisterPage').then((module) => ({ default: module.RegisterPage })))
const AdminRegisterPage = lazy(() => import('@/features/auth/pages/AdminRegisterPage').then((module) => ({ default: module.AdminRegisterPage })))
const ForgotPasswordPage = lazy(() => import('@/features/auth/pages/ForgotPasswordPage').then((module) => ({ default: module.ForgotPasswordPage })))
const DashboardPage = lazy(() => import('@/features/dashboard/pages/DashboardPage').then((module) => ({ default: module.DashboardPage })))
const FacultyDashboard = lazy(() => import('@/features/dashboard/pages/FacultyDashboard').then((module) => ({ default: module.FacultyDashboard })))
const FacultyReservationPage = lazy(() => import('@/features/borrowing/FacultyReservationPage').then((module) => ({ default: module.FacultyReservationPage })))
const LenderDashboard = lazy(() => import('@/features/dashboard/pages/LenderDashboard').then((module) => ({ default: module.LenderDashboard })))
const AdminDashboard = lazy(() => import('@/features/dashboard/pages/AdminDashboard').then((module) => ({ default: module.AdminDashboard })))
const UsersPage = lazy(() => import('@/features/admin/UsersPage').then((module) => ({ default: module.UsersPage })))
const RequestsPage = lazy(() => import('@/features/borrowing/RequestsPage').then((module) => ({ default: module.RequestsPage })))
const HistoryPage = lazy(() => import('@/features/borrowing/HistoryPage').then((module) => ({ default: module.HistoryPage })))
const DisputesPage = lazy(() => import('@/features/disputes/DisputesPage').then((module) => ({ default: module.DisputesPage })))
const EquipmentPage = lazy(() => import('@/features/equipment/EquipmentPage').then((module) => ({ default: module.EquipmentPage })))
const MyListingsPage = lazy(() => import('@/features/equipment/MyListingsPage').then((module) => ({ default: module.MyListingsPage })))
const EquipmentApprovalPage = lazy(() => import('@/features/equipment/EquipmentApprovalPage').then((module) => ({ default: module.EquipmentApprovalPage })))
const NotificationsPage = lazy(() => import('@/features/notifications/NotificationsPage').then((module) => ({ default: module.NotificationsPage })))
const ReportsPage = lazy(() => import('@/features/reports/ReportsPage').then((module) => ({ default: module.ReportsPage })))
const ProfilePage = lazy(() => import('@/features/profile/ProfilePage').then((module) => ({ default: module.ProfilePage })))
const NotFoundPage = lazy(() => import('@/pages/NotFoundPage').then((module) => ({ default: module.NotFoundPage })))

function RouteFallback() {
  return <div className="min-h-screen space-y-4 bg-zinc-50 p-6 dark:bg-zinc-950"><Skeleton className="h-8 w-48" /><Skeleton className="h-24 w-full" /><Skeleton className="h-56 w-full" /></div>
}

function PublicOnly({ children }: { children: ReactNode }) {
  const { isAuthenticated, isLoading, profile } = useAuth()
  if (isLoading) return <LoadingSpinner />
  if (isAuthenticated && profile && (!profile.is_activated || profile.activation_status !== 'Approved')) {
    return <Navigate to="/login" replace />
  }
  if (isAuthenticated) return <Navigate to={redirectByRole(profile?.role)} replace />
  return children
}

function WorkspaceLayout() {
  return <ProtectedRoute><AppLayout /></ProtectedRoute>
}

export function AppRoutes() {
  return (
    <Suspense fallback={<RouteFallback />}>
    <Routes>
      <Route path="/" element={<LandingPage />} />
      <Route path="/login" element={<PublicOnly><LoginPage /></PublicOnly>} />
      <Route path="/register" element={<PublicOnly><RegisterPage /></PublicOnly>} />
      <Route path="/admin/register" element={<PublicOnly><AdminRegisterPage /></PublicOnly>} />
      <Route path="/forgot-password" element={<ForgotPasswordPage />} />
      <Route element={<WorkspaceLayout />}>
        <Route path="/dashboard" element={<ProtectedRoute allowedRoles={['Borrower']}><DashboardPage /></ProtectedRoute>} />
        <Route path="/faculty/dashboard" element={<ProtectedRoute allowedRoles={['Faculty']}><FacultyDashboard /></ProtectedRoute>} />
        <Route path="/faculty/reservations" element={<ProtectedRoute allowedRoles={['Faculty']}><FacultyReservationPage /></ProtectedRoute>} />
        <Route path="/lender/dashboard" element={<ProtectedRoute allowedRoles={['Lender']}><LenderDashboard /></ProtectedRoute>} />
        <Route path="/admin/dashboard" element={<ProtectedRoute allowedRoles={['Admin']}><AdminDashboard /></ProtectedRoute>} />
        <Route path="/admin/users" element={<ProtectedRoute allowedRoles={['Admin']}><UsersPage /></ProtectedRoute>} />
        <Route path="/equipment" element={<EquipmentPage />} />
        <Route path="/admin/equipment-approvals" element={<ProtectedRoute allowedRoles={['Admin']}><EquipmentApprovalPage /></ProtectedRoute>} />
        <Route path="/lender/listings" element={<ProtectedRoute allowedRoles={['Lender']}><MyListingsPage /></ProtectedRoute>} />
        <Route path="/requests" element={<RequestsPage />} />
        <Route path="/history" element={<HistoryPage />} />
        <Route path="/reports" element={<ProtectedRoute allowedRoles={['Admin']}><ReportsPage /></ProtectedRoute>} />
        <Route path="/notifications" element={<NotificationsPage />} />
        <Route path="/profile" element={<ProfilePage />} />
        <Route path="/disputes" element={<ProtectedRoute allowedRoles={['Admin']}><DisputesPage /></ProtectedRoute>} />
      </Route>
      <Route path="*" element={<NotFoundPage />} />
    </Routes>
    </Suspense>
  )
}
