import { describe, expect, it } from 'vitest';
import { normalizarCodigo } from '../../../lib/leitorCodigo';
import { linkCampoDaMaquina } from '../components/MachineQrLabel';
import { maquinaPeloCodigo } from './maquinaPorCodigo';

const A = { id: '3f2a9c1e-8b7d-4e6f-9a10-1b2c3d4e5f60', nome: 'MF 4292', placa: 'ABC-1D23' };
const B = { id: '9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d', nome: 'Caminhão 2', placa: null };

describe('máquina pelo código lido na câmera', () => {
  it('lê o link do QR da etiqueta (o leitor tira hífens e põe em maiúsculas)', () => {
    const lido = normalizarCodigo(linkCampoDaMaquina('https://app.tauze.com.br', B.id));
    expect(maquinaPeloCodigo([A, B], lido)?.id).toBe(B.id);
  });
  it('aceita placa ou nome exatos, sem diferenciar pontuação', () => {
    expect(maquinaPeloCodigo([A, B], 'abc 1d23')?.id).toBe(A.id);
    expect(maquinaPeloCodigo([A, B], 'Caminhão-2')?.id).toBe(B.id);
  });
  it('código desconhecido ou vazio não escolhe máquina', () => {
    expect(maquinaPeloCodigo([A, B], '7891234567895')).toBeUndefined();
    expect(maquinaPeloCodigo([A, B], '')).toBeUndefined();
    expect(maquinaPeloCodigo([], A.id)).toBeUndefined();
  });
});
