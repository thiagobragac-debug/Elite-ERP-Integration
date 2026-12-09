import React from 'react';
import { describe, it, expect } from 'vitest';
import { render, screen } from '@testing-library/react';
import { AuditLogTimelineModal } from './AuditLogTimelineModal';

describe('AuditLogTimelineModal (PCT-03d)', () => {
  it('mostra o resumo da auditoria e nunca o conteúdo do registro do cliente', () => {
    render(
      <AuditLogTimelineModal
        isOpen
        onClose={() => undefined}
        selectedAuditTenant={{ id: 't1-uuid-completo', name: 'Fazenda ZZ03' }}
        logsLoading={false}
        auditLogs={[
          {
            id: 'l1',
            action: 'UPDATE',
            entity: 'animais',
            entity_id: 'a1',
            created_at: '2026-12-09T10:00:00.000Z',
            description: 'Atualização: ZZ03-001',
            new_data: { segredo_zz03: 'valor-do-cliente' },
          },
        ]}
      />
    );
    expect(screen.getByText('Atualização: ZZ03-001')).toBeTruthy();
    expect(screen.queryByText(/segredo_zz03/)).toBeNull();
    expect(screen.queryByText(/valor-do-cliente/)).toBeNull();
  });
});
