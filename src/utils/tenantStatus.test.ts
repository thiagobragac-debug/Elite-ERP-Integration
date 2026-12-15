import { describe, it, expect } from 'vitest';
import { clienteSoConsulta, normalizarStatusCliente } from './tenantStatus';
import { diasDeAtraso } from '../hooks/useAtrasoDaAssinatura';

describe('normalizarStatusCliente (SAAS-06)', () => {
  it('traduz os valores antigos para os quatro do banco', () => {
    expect(normalizarStatusCliente('Ativo')).toBe('ativo');
    expect(normalizarStatusCliente('Trial')).toBe('ativo');
    expect(normalizarStatusCliente('Suspenso')).toBe('suspenso');
    expect(normalizarStatusCliente('bloqueado')).toBe('suspenso');
    expect(normalizarStatusCliente('Bloqueio Parcial')).toBe('somente_leitura');
    expect(normalizarStatusCliente('somente_leitura')).toBe('somente_leitura');
    expect(normalizarStatusCliente('Cancelado')).toBe('cancelado');
  });

  it('vazio ou desconhecido vira ativo (igual ao gatilho do banco)', () => {
    expect(normalizarStatusCliente(null)).toBe('ativo');
    expect(normalizarStatusCliente(undefined)).toBe('ativo');
    expect(normalizarStatusCliente('qualquer coisa')).toBe('ativo');
  });

  it('só consulta = somente_leitura e cancelado', () => {
    expect(clienteSoConsulta('somente_leitura')).toBe(true);
    expect(clienteSoConsulta('Cancelado')).toBe(true);
    expect(clienteSoConsulta('ativo')).toBe(false);
    expect(clienteSoConsulta('suspenso')).toBe(false);
  });
});

describe('diasDeAtraso', () => {
  const hoje = new Date(2026, 11, 9, 23, 30); // 09/12/2026 à noite
  it('conta pelo calendário, sem depender da hora', () => {
    expect(diasDeAtraso('2026-12-01', hoje)).toBe(8);
    expect(diasDeAtraso('2026-12-09', hoje)).toBe(0);
  });
  it('vencimento futuro não dá atraso negativo', () => {
    expect(diasDeAtraso('2026-12-20', hoje)).toBe(0);
  });
});
