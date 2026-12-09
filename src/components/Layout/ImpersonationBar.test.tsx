import React from 'react';
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { render, screen, act, fireEvent } from '@testing-library/react';

const sair = vi.fn().mockResolvedValue(undefined);
vi.mock('../../lib/suporteAcesso', () => ({ sairDoModoSuporte: (o: string) => sair(o) }));

let perfil: { role: string } | null = { role: 'SAAS_ADMIN' };
vi.mock('../../contexts/TenantContext', () => ({
  useTenantCore: () => ({ tenant: { nome: 'Fazenda ZZ03' } }),
  useTenantProfile: () => ({ userProfile: perfil }),
}));

import { ImpersonationBar } from './ImpersonationBar';
import { SUPORTE_STORAGE_KEY, gravarAcessoSuporte } from '../../utils/suporteAcesso';

const gravar = (minutos: number) =>
  gravarAcessoSuporte({
    tenantId: 't1',
    tenantNome: 'Fazenda ZZ03',
    inicio: new Date().toISOString(),
    expiraEm: new Date(Date.now() + minutos * 60000).toISOString(),
  });

describe('ImpersonationBar', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-09T10:00:00.000Z'));
    localStorage.clear();
    sair.mockClear();
    perfil = { role: 'SAAS_ADMIN' };
  });
  afterEach(() => vi.useRealTimers());

  it('não aparece sem acesso do suporte', () => {
    render(<ImpersonationBar />);
    expect(screen.queryByRole('alert')).toBeNull();
  });

  it('não aparece para quem não é super admin', () => {
    gravar(30);
    perfil = { role: 'ADMIN' };
    render(<ImpersonationBar />);
    expect(screen.queryByRole('alert')).toBeNull();
    expect(sair).not.toHaveBeenCalled();
  });

  it('mostra o cliente e o tempo que falta', () => {
    gravar(30);
    render(<ImpersonationBar />);
    expect(screen.getByRole('alert').textContent).toContain('Fazenda ZZ03');
    expect(screen.getByRole('alert').textContent).toContain('30 minutos');
  });

  it('Sair registra a saída manual uma vez só', () => {
    gravar(30);
    render(<ImpersonationBar />);
    fireEvent.click(screen.getByRole('button', { name: /sair/i }));
    expect(sair).toHaveBeenCalledTimes(1);
    expect(sair).toHaveBeenCalledWith('manual');
    expect(screen.getByRole('alert').textContent).toContain('encerrado');
  });

  it('ao vencer o prazo, sai sozinho e deixa o aviso na tela', () => {
    gravar(1);
    render(<ImpersonationBar />);
    expect(sair).not.toHaveBeenCalled();
    act(() => {
      vi.advanceTimersByTime(75000);
    });
    expect(sair).toHaveBeenCalledTimes(1);
    expect(sair).toHaveBeenCalledWith('expirado');
    expect(screen.getByRole('alert').textContent).toContain('encerrado');
  });

  it('ao voltar para a aba depois do prazo, confere na hora', () => {
    gravar(1);
    render(<ImpersonationBar />);
    vi.setSystemTime(new Date('2026-12-09T10:05:00.000Z'));
    act(() => {
      document.dispatchEvent(new Event('visibilitychange'));
    });
    expect(sair).toHaveBeenCalledWith('expirado');
  });

  it('a chave de outra aba removida esconde a faixa', () => {
    gravar(30);
    render(<ImpersonationBar />);
    localStorage.removeItem(SUPORTE_STORAGE_KEY);
    act(() => {
      window.dispatchEvent(new StorageEvent('storage', { key: SUPORTE_STORAGE_KEY }));
    });
    expect(screen.queryByRole('alert')).toBeNull();
  });
});
