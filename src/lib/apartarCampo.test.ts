import { describe, expect, it, vi } from 'vitest';
import { gruposDeApartacao, mudarDeLote } from './apartarCampo';

const enviar = vi.hoisted(() => vi.fn());
vi.mock('./offlineJobHandlers', () => ({
  enfileirarOuExecutar: enviar,
  novaChave: () => 'k',
  usuarioAtualId: async () => 'u1',
}));

describe('Modo Campo', () => {
  it('parte foi e o resto foi recusado: diz quantos foram e quais, para não mandar de novo', async () => {
    const mudar = () =>
      mudarDeLote({
        tenantId: 't1',
        animais: [
          { id: '1', lote_id: 'a' },
          { id: '2', lote_id: 'b' },
          { id: '3', lote_id: 'b' },
        ],
        destino: { id: 'z', nome: 'Engorda' },
        data: '2026-12-25',
        motivo: 'Apartação',
      });
    enviar.mockResolvedValueOnce('saved').mockRejectedValueOnce(new Error('Lote cheio.'));
    await expect(mudar()).rejects.toMatchObject({
      movidos: ['1'],
      message: '1 de 3 animais foram para Engorda. Os outros continuam onde estavam: Lote cheio.',
    });
    enviar.mockReset().mockRejectedValueOnce(new Error('Lote cheio.'));
    await expect(mudar()).rejects.toThrow(/^Lote cheio\.$/);
    enviar.mockReset().mockResolvedValueOnce('queued').mockResolvedValueOnce('saved');
    await expect(mudar()).resolves.toBe('queued');
  });

  it('agrupa a apartação por lote de origem', () => {
    expect(
      gruposDeApartacao(
        [
          { id: '1', lote_id: 'a' },
          { id: '2', lote_id: null },
          { id: '3', lote_id: 'z' },
          { id: '4', lote_id: 'a' },
        ],
        'z'
      )
    ).toEqual([
      { origem: 'a', ids: ['1', '4'] },
      { origem: null, ids: ['2'] },
    ]);
  });
});
