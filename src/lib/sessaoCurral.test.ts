import { readFileSync } from 'node:fs';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { arquivosDoCodigo } from '../__tests__/arquivosDoCodigo';

const salvarPesagens = vi.fn();
const salvarManejoSanitario = vi.fn();
const guardarRemanejamento = vi.fn();
vi.mock('./offlineJobHandlers', () => ({
  salvarPesagens: (...a: unknown[]) => salvarPesagens(...a),
  salvarManejoSanitario: (...a: unknown[]) => salvarManejoSanitario(...a),
  guardarRemanejamento: (...a: unknown[]) => guardarRemanejamento(...a),
}));
const rpc = vi.fn();
vi.mock('./supabase', () => ({ supabase: { rpc: (...a: unknown[]) => rpc(...a) } }));

import { executarSessaoCurral, marcasDeOutrosAnimais, pesagemJaEntrou } from './sessaoCurral';
import { comUuidEstavel, resumirOperacoes } from '../utils/curral';

const pesagem = (id: string, peso = 300) => ({
  tenant_id: 't1',
  fazenda_id: 'f1',
  animal_id: id,
  peso,
  data_pesagem: '2026-12-20',
});
const vacina = (ids: string[]) => ({
  animal_ids: ids,
  tipo: 'vacina',
  titulo: 'Aftosa',
  data_manejo: '2026-12-20',
  produto: 'Aftosa',
  produto_id: 'p1',
  dose: '5 ml',
  via_aplicacao: null,
  local_aplicacao: null,
  carencia_abate_dias: 0,
  observacao: '',
  status: 'REALIZADO',
});
const sessao = (extra: Record<string, unknown> = {}) => ({
  tenantId: 't1',
  sessaoId: 's1',
  data: '2026-12-20',
  pesagens: [pesagem('a1'), pesagem('a2')],
  brincos: {},
  sanitario: [{ fazendaId: 'f1', itens: [vacina(['a1', 'a2'])] }],
  castracao: { animalIds: ['a1'], metodo: 'CIRURGICA' },
  desmama: null,
  remanejamentos: [],
  userId: 'u1',
  confirmarDesmama: async () => true,
  ...extra,
});

describe('executarSessaoCurral: salvar de novo só manda o que faltou (G1)', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    salvarPesagens.mockResolvedValue('saved');
    salvarManejoSanitario.mockResolvedValue('saved');
    rpc.mockResolvedValue({ data: { castrados: 1 }, error: null });
  });

  it('castração sem sinal: a segunda tentativa não aplica a vacina outra vez', async () => {
    const feitas = new Set<string>();
    salvarPesagens.mockResolvedValueOnce('queued');
    salvarManejoSanitario.mockResolvedValueOnce('queued');
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'Failed to fetch' }, status: 0 });
    const r1 = resumirOperacoes(await executarSessaoCurral({ ...sessao(), feitas } as never));
    expect(r1.completo).toBe(false);

    const r2 = resumirOperacoes(await executarSessaoCurral({ ...sessao(), feitas } as never));
    expect(r2.completo).toBe(true);
    expect(r2.operacoes.map((o) => o.chave)).toEqual(['CASTRACAO']);
    expect(salvarPesagens).toHaveBeenCalledTimes(1);
    expect(salvarManejoSanitario).toHaveBeenCalledTimes(1);
    expect(rpc).toHaveBeenCalledTimes(2);
  });

  it('peso gravado e vacina recusada: a segunda tentativa manda só a vacina', async () => {
    const feitas = new Set<string>();
    salvarManejoSanitario.mockRejectedValueOnce(new Error('Saldo insuficiente'));
    await executarSessaoCurral({ ...sessao({ castracao: null }), feitas } as never);
    expect(pesagemJaEntrou(feitas, pesagem('a1'))).toBe(true);
    // peso corrigido depois de salvo não é o mesmo lançamento
    expect(pesagemJaEntrou(feitas, pesagem('a1', 310))).toBe(false);

    const r2 = await executarSessaoCurral({ ...sessao({ castracao: null }), feitas } as never);
    expect(resumirOperacoes(r2).operacoes.map((o) => o.chave)).toEqual(['SANITARIO']);
    expect(salvarPesagens).toHaveBeenCalledTimes(1);
    expect(salvarManejoSanitario).toHaveBeenCalledTimes(2);
  });

  it('animal acrescentado entre as tentativas: só ele recebe a vacina e a pesagem', async () => {
    const feitas = new Set<string>();
    await executarSessaoCurral({ ...sessao(), feitas } as never);
    await executarSessaoCurral({
      ...sessao({
        pesagens: [pesagem('a1'), pesagem('a2'), pesagem('a3')],
        sanitario: [{ fazendaId: 'f1', itens: [vacina(['a1', 'a2', 'a3'])] }],
      }),
      feitas,
    } as never);
    expect(salvarPesagens.mock.calls[1][0].map((p: any) => p.animal_id)).toEqual(['a3']);
    expect(salvarManejoSanitario.mock.calls[1][0]).toEqual([
      expect.objectContaining({ animal_id: 'a3', animal_ids: undefined }),
    ]);
  });

  it('segundo grupo da mesma sessão para o mesmo lote usa outra chave (o servidor não o ignora)', async () => {
    const feitas = new Set<string>();
    rpc.mockResolvedValue({ data: { success: true, transferred: 1 }, error: null });
    const mover = (animalIds: string[]) =>
      executarSessaoCurral({
        ...sessao({
          pesagens: [],
          sanitario: [],
          castracao: null,
          remanejamentos: [{ origemLoteId: 'l1', destinoLoteId: 'l2', animalIds }],
        }),
        feitas,
      } as never);
    await mover(['a1']);
    await mover(['a1', 'a2']);
    expect(rpc).toHaveBeenCalledTimes(2);
    const [c1, c2] = rpc.mock.calls.map((c) => c[1]);
    expect(c2.p_animal_ids).toEqual(['a2']);
    expect(c1.p_chave).not.toBe(c2.p_chave);
  });

  it('sem `feitas` (ou primeira vez) tudo vai, como antes', async () => {
    const r = resumirOperacoes(await executarSessaoCurral(sessao() as never));
    expect(r.operacoes.map((o) => o.chave)).toEqual(['PESAGENS', 'SANITARIO', 'CASTRACAO']);
  });

  it('fim da sessão: guarda só as marcas dos animais de outro lote', () => {
    const f = new Set(['PESAGENS|a1|2026-12-20|300', 'SANITARIO|b1|2026-12-20|p1']);
    expect([...marcasDeOutrosAnimais(f, ['a1'])]).toEqual(['SANITARIO|b1|2026-12-20|p1']);
  });
});

describe('comUuidEstavel: manejo por fazenda repetido não vira segunda dose', () => {
  it('mesmo conteúdo, mesmo identificador; conteúdo ou fazenda diferente, outro', () => {
    const mapa = new Map<string, string>();
    const uuid = (item: object, faz: string) => comUuidEstavel([item], faz, mapa)[0].client_uuid;
    const a = uuid({ animal_id: 'a1', dose: '5 ml' }, 'f1');
    expect(uuid({ animal_id: 'a1', dose: '5 ml' }, 'f1')).toBe(a);
    expect(uuid({ animal_id: 'a1', dose: '6 ml' }, 'f1')).not.toBe(a);
    expect(uuid({ animal_id: 'a1', dose: '5 ml' }, 'f2')).not.toBe(a);
  });
});

describe('trava: toda tela que grava em partes sabe o que já entrou', () => {
  const telas = arquivosDoCodigo('src', /\.tsx$/).map((a) => [a, readFileSync(a, 'utf8')] as const);
  it('a sessão de curral recebe `feitas`', () => {
    const usam = telas.filter(([, t]) => t.includes('executarSessaoCurral({'));
    expect(usam.length).toBeGreaterThan(1);
    expect(usam.filter(([, t]) => !/feitas: feitasRef\.current/.test(t)).map(([a]) => a)).toEqual(
      []
    );
  });
  it('manejo gravado fazenda por fazenda usa identificador estável', () => {
    const porFazenda = telas.filter(([, t]) =>
      /for \([^\n]*\)[^]{0,1200}?await salvarManejoSanitario\(/.test(t)
    );
    expect(porFazenda.length).toBeGreaterThan(1);
    expect(porFazenda.filter(([, t]) => !/comUuidEstavel\(/.test(t)).map(([a]) => a)).toEqual([]);
  });
});
