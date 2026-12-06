import React from 'react';
import { SentryErrorFallback } from './SentryErrorFallback';
import { isSentryEnabled, loadSentry } from '../../lib/sentry';

/**
 * Error boundary raiz da aplicação.
 *
 * Substitui o `Sentry.ErrorBoundary` para que o SDK do Sentry não precise estar
 * no bundle inicial: o erro é reportado via import dinâmico (captureException) e
 * o ID do evento é entregue ao fallback quando o envio termina.
 */
interface RootErrorBoundaryProps {
  children: React.ReactNode;
}

interface RootErrorBoundaryState {
  error: Error | null;
  componentStack: string | null;
  eventId: string | null;
}

const INITIAL_STATE: RootErrorBoundaryState = { error: null, componentStack: null, eventId: null };

export class RootErrorBoundary extends React.Component<
  RootErrorBoundaryProps,
  RootErrorBoundaryState
> {
  state: RootErrorBoundaryState = INITIAL_STATE;

  static getDerivedStateFromError(error: unknown): Partial<RootErrorBoundaryState> {
    return { error: error instanceof Error ? error : new Error(String(error)) };
  }

  componentDidCatch(error: Error, info: React.ErrorInfo): void {
    const componentStack = info.componentStack ?? null;
    this.setState({ componentStack });

    if (!isSentryEnabled()) {
      return;
    }
    loadSentry()
      .then((Sentry) => {
        const eventId = Sentry.captureException(error, {
          contexts: { react: { componentStack: componentStack ?? undefined } },
        });
        this.setState({ eventId });
      })
      .catch(() => {
        // SDK indisponível: o fallback aparece sem ID de evento
      });
  }

  private resetError = (): void => {
    this.setState(INITIAL_STATE);
  };

  render(): React.ReactNode {
    const { error, componentStack, eventId } = this.state;
    if (error) {
      return (
        <SentryErrorFallback
          error={error}
          componentStack={componentStack}
          eventId={eventId}
          resetError={this.resetError}
        />
      );
    }
    return this.props.children;
  }
}
