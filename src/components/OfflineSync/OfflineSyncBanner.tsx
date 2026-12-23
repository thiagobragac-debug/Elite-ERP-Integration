/**
 * OfflineSyncBanner Component
 *
 * Displays offline status banner with pending operations count.
 *
 * **Validates: Requirement 9.3**
 * - THE PWA SHALL display a banner showing "Você está offline" with the number of pending operations
 *
 * Usage:
 * ```tsx
 * import { OfflineSyncBanner } from './components/OfflineSync/OfflineSyncBanner';
 *
 * function App() {
 *   return (
 *     <>
 *       <OfflineSyncBanner />
 *       {/* rest of app *\/}
 *     </>
 *   );
 * }
 * ```
 */

import React from 'react';
import { useOfflineSync } from '../../contexts/OfflineSyncContext';
import { WifiOff, RefreshCw } from 'lucide-react';

export const OfflineSyncBanner: React.FC = () => {
  const { isOnline, pendingCount, syncQueue } = useOfflineSync();

  // Don't show banner when online and no pending operations
  if (isOnline && pendingCount === 0) {
    return null;
  }

  // O projeto não usa Tailwind: sem estilo próprio a faixa entrava no fluxo da página e espremia o conteúdo.
  return (
    <div
      role="status"
      aria-live="polite"
      style={{
        position: 'fixed',
        left: 12,
        right: 12,
        bottom: 12,
        zIndex: 9999,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 12,
        flexWrap: 'wrap',
        padding: '10px 16px',
        borderRadius: 12,
        fontSize: 13,
        fontWeight: 600,
        boxShadow: '0 4px 16px rgba(0,0,0,.25)',
        background: isOnline ? '#2563eb' : '#facc15',
        color: isOnline ? '#fff' : '#111827',
      }}
    >
      <WifiOff size={16} />
      <span>
        {isOnline
          ? `Você está online. ${pendingCount} operação(ões) pendente(s) de sincronização.`
          : pendingCount > 0
            ? `Você está offline. ${pendingCount} operação(ões) serão sincronizadas quando voltar online.`
            : 'Você está offline.'}
      </span>
      {isOnline && pendingCount > 0 && (
        <button
          type="button"
          onClick={() => syncQueue()}
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: 4,
            padding: '4px 12px',
            borderRadius: 8,
            border: 'none',
            cursor: 'pointer',
            background: 'rgba(255,255,255,.25)',
            color: 'inherit',
            fontWeight: 700,
          }}
        >
          <RefreshCw size={12} />
          Sincronizar Agora
        </button>
      )}
    </div>
  );
};
