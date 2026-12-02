import { Component, type ErrorInfo, type ReactNode } from 'react'

interface RenderErrorBoundaryProps {
  children: ReactNode
}

interface RenderErrorBoundaryState {
  error: Error | null
}

export class RenderErrorBoundary extends Component<
  RenderErrorBoundaryProps,
  RenderErrorBoundaryState
> {
  state: RenderErrorBoundaryState = { error: null }

  static getDerivedStateFromError(error: Error): RenderErrorBoundaryState {
    return { error }
  }

  componentDidCatch(error: Error, info: ErrorInfo) {
    console.error('BorrowIT failed to render:', error, info.componentStack)
  }

  render() {
    if (!this.state.error) return this.props.children

    return (
      <main className="flex min-h-screen items-center justify-center bg-zinc-50 px-5 text-zinc-950 dark:bg-zinc-950 dark:text-zinc-50">
        <section className="w-full max-w-lg rounded-xl border border-zinc-200 bg-white p-6 dark:border-zinc-800 dark:bg-zinc-900">
          <h1 className="text-lg font-semibold">This page could not be displayed.</h1>
          <p className="mt-2 text-sm text-zinc-600 dark:text-zinc-400">
            Reload BorrowIT. If the problem continues, contact your administrator.
          </p>
          {import.meta.env.DEV && (
            <pre className="mt-4 overflow-auto rounded-lg bg-zinc-100 p-3 text-xs text-red-700 dark:bg-zinc-950 dark:text-red-300">
              {this.state.error.message}
            </pre>
          )}
          <button
            type="button"
            onClick={() => window.location.reload()}
            className="mt-5 h-10 rounded-lg bg-pink-700 px-4 text-sm font-semibold text-white hover:bg-pink-800"
          >
            Reload page
          </button>
        </section>
      </main>
    )
  }
}
