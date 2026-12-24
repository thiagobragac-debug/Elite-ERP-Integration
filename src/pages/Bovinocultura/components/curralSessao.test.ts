import { describe, it, expect } from 'vitest';
import {
  desfazLeitura,
  montaItensDaSessao,
  montaPesagensDaSessao,
  normalizaLeitura,
  registraLeitura,
  type AnimalLido,
  type ManejoDaSessao,
} from './curralSessao';

const animal = (n: number, extra: Partial<AnimalLido> = {}): AnimalLido => ({
  id: `a${n}`,
  brinco: `B${n}`,
  ...extra,
});
const manejo: ManejoDaSessao = {
  chave: 'm1',
  tipo: 'vacina',
  titulo: 'Aftosa',
  produto: 'Aftosa X',
  produto_id: 'p1',
  dose: '2 ml',
  via_aplicacao: 'SC',
};

describe('Sessão de curral (SAN-21)', () => {
  it('normaliza a leitura do bastão', () => {
    expect(normalizaLeitura(' 900 000\n001 ')).toBe('900 000 001');
  });

  it('5 brincos lidos em sequência → 5 na lista; repetido é recusado', () => {
    let lidos: AnimalLido[] = [];
    for (let i = 1; i <= 5; i++) {
      const r = registraLeitura(lidos, animal(i));
      expect(r.tipo).toBe('ok');
      if (r.tipo === 'ok') {
        lidos = r.lidos;
      }
    }
    expect(lidos).toHaveLength(5);
    expect(registraLeitura(lidos, animal(3))).toEqual({ tipo: 'repetido', brinco: 'B3' });
  });

  it('desfazer tira só o animal escolhido', () => {
    expect(desfazLeitura([animal(1), animal(2)], 'a1').map((a) => a.id)).toEqual(['a2']);
  });

  it('encerrar com 5 animais gera UM item com animal_ids; com 1 animal, o formato individual', () => {
    const lidos = [1, 2, 3, 4, 5].map((n) => animal(n));
    const itens = montaItensDaSessao([manejo], lidos, '2026-12-15', 'João', () => 'u-1');
    expect(itens).toHaveLength(1);
    expect(itens[0].animal_ids).toEqual(['a1', 'a2', 'a3', 'a4', 'a5']);
    expect(itens[0].animal_id).toBeUndefined();
    expect(itens[0].client_uuid).toBe('u-1');
    const um = montaItensDaSessao([manejo], [animal(1)], '2026-12-15', '', () => 'u-2');
    expect(um[0].animal_id).toBe('a1');
    expect(um[0].animal_ids).toBeUndefined();
  });

  it('dois manejos na sessão geram dois itens, cada um com o seu client_uuid', () => {
    let n = 0;
    const itens = montaItensDaSessao(
      [manejo, { ...manejo, chave: 'm2', titulo: 'Ivermectina', produto_id: 'p2' }],
      [animal(1), animal(2)],
      '2026-12-15',
      '',
      () => `u-${++n}`
    );
    expect(itens.map((i) => i.client_uuid)).toEqual(['u-1', 'u-2']);
  });

  it('sem animal lido não envia nada; pesagem só de quem teve peso válido', () => {
    expect(montaItensDaSessao([manejo], [], '2026-12-15', '', () => 'x')).toEqual([]);
    const p = montaPesagensDaSessao(
      [animal(1, { peso: '412,5' }), animal(2, { peso: '' }), animal(3, { peso: '3' })],
      't1',
      'f1',
      '2026-12-15'
    );
    expect(p).toHaveLength(1);
    expect(p[0]).toMatchObject({ animal_id: 'a1', peso: 412.5, fazenda_id: 'f1' });
  });
});
