import { describe, expect, it, vi } from 'vitest';
import {
  cancelarAssinaturaDoCliente,
  criarAdaptadorAsaas,
  criarAdaptadorPagarme,
  ErroCobranca,
  type Adaptador,
} from '../../supabase/functions/_shared/gateways.ts';
import {
  carimboDeArquivo,
  celulaCsv,
  manifestoCsv,
  montarCsv,
  nomeDoCsv,
  textoLeiaMe,
} from '../../supabase/functions/_shared/exportacao.ts';

// PCT-02 · SAAS-10: cancelamento no gateway (404 = sucesso; falha impede marcar cancelado) e CSV da exportação.

const json = (corpo: unknown, status = 200) =>
  new Response(JSON.stringify(corpo), { status, headers: { 'Content-Type': 'application/json' } });

const cfg = {
  asaasKey: 'chave-asaas',
  asaasUrl: 'https://sandbox.asaas.com',
  pagarmeKey: 'sk_test_x',
  pagarmeUrl: 'https://api.pagar.me/core/v5',
};

const adaptador = (id: 'asaas' | 'pagarme', extra: Partial<Adaptador> = {}): Adaptador => ({
  id,
  criarCobranca: vi.fn(),
  consultarCobranca: vi.fn(async () => null),
  cancelarAssinatura: vi.fn(async () => {}),
  cancelarCobranca: vi.fn(async () => {}),
  ...extra,
});

describe('adaptadores: cancelar o que já não existe (404) não é erro', () => {
  it('Asaas: DELETE da assinatura com 404 conta como cancelada; 500 continua sendo erro', async () => {
    const f404 = vi.fn(async () => json({ errors: [{ description: 'Não encontrado' }] }, 404));
    await expect(
      criarAdaptadorAsaas(cfg, f404 as any).cancelarAssinatura('sub_1')
    ).resolves.toBeUndefined();
    expect(f404.mock.calls[0][0]).toContain('/subscriptions/sub_1');
    expect((f404.mock.calls[0] as any)[1].method).toBe('DELETE');

    const f500 = vi.fn(async () => json({ errors: [{ description: 'Instável' }] }, 500));
    await expect(criarAdaptadorAsaas(cfg, f500 as any).cancelarAssinatura('sub_1')).rejects.toThrow(
      'Instável'
    );
  });

  it('Asaas: cobrança avulsa inexistente (404) também é aceita', async () => {
    const f404 = vi.fn(async () => json({ errors: [{ description: 'Não encontrado' }] }, 404));
    await expect(
      criarAdaptadorAsaas(cfg, f404 as any).cancelarCobranca!('pay_1')
    ).resolves.toBeUndefined();
  });

  it('Pagar.me: 404 vira sucesso; 422 continua erro', async () => {
    const f404 = vi.fn(async () => json({ message: 'Subscription not found' }, 404));
    await expect(
      criarAdaptadorPagarme(cfg, f404 as any).cancelarAssinatura('sub_x')
    ).resolves.toBeUndefined();
    const f422 = vi.fn(async () => json({ message: 'Invalid' }, 422));
    await expect(
      criarAdaptadorPagarme(cfg, f422 as any).cancelarAssinatura('sub_x')
    ).rejects.toThrow('Invalid');
  });
});

describe('cancelarAssinaturaDoCliente', () => {
  const tenant = { gateway_ids: { assinatura: { gateway: 'asaas', subscriptionId: 'sub_1' } } };

  it('cancela a recorrência no gateway dono e as cobranças avulsas abertas', async () => {
    const asaas = adaptador('asaas');
    const r = await cancelarAssinaturaDoCliente({ adaptadores: { asaas } }, tenant, [
      { gateway_payment_ids: { asaas_payment: 'pay_9' } },
      { gateway_payment_ids: null },
    ]);
    expect(r.assinaturaCancelada).toBe(true);
    expect(asaas.cancelarAssinatura).toHaveBeenCalledWith('sub_1');
    expect(asaas.cancelarCobranca).toHaveBeenCalledWith('pay_9');
  });

  it('se o gateway falha, lança erro (o banco não pode marcar cancelado) e não esconde o motivo do cliente', async () => {
    const asaas = adaptador('asaas', {
      cancelarAssinatura: vi.fn(async () => {
        throw new Error('timeout bruto do gateway');
      }),
    });
    const erro = await cancelarAssinaturaDoCliente({ adaptadores: { asaas } }, tenant, []).catch(
      (e) => e
    );
    expect(erro).toBeInstanceOf(ErroCobranca);
    expect(erro.status).toBe(502);
    expect(erro.message).not.toContain('timeout bruto');
  });

  it('gateway da assinatura sem chave configurada: recusa em vez de fingir que cancelou', async () => {
    const erro = await cancelarAssinaturaDoCliente({ adaptadores: {} }, tenant, []).catch((e) => e);
    expect(erro).toBeInstanceOf(ErroCobranca);
    expect(erro.status).toBe(503);
  });

  it('sem recorrência no gateway (pagamento manual): só limpa as cobranças abertas', async () => {
    const asaas = adaptador('asaas');
    const r = await cancelarAssinaturaDoCliente({ adaptadores: { asaas } }, { gateway_ids: {} }, [
      { gateway_payment_ids: { asaas_payment: 'pay_2' } },
    ]);
    expect(r.assinaturaCancelada).toBe(false);
    expect(asaas.cancelarAssinatura).not.toHaveBeenCalled();
    expect(asaas.cancelarCobranca).toHaveBeenCalledWith('pay_2');
  });

  it('falha ao derrubar uma cobrança avulsa não impede o cancelamento (melhor esforço)', async () => {
    const asaas = adaptador('asaas', {
      cancelarCobranca: vi.fn(async () => {
        throw new Error('fora do ar');
      }),
    });
    const r = await cancelarAssinaturaDoCliente({ adaptadores: { asaas } }, tenant, [
      { gateway_payment_ids: { asaas_payment: 'pay_3' } },
    ]);
    expect(r.assinaturaCancelada).toBe(true);
  });

  it('assinatura aberta de troca ainda não paga cai junto, mas a vigente não é cancelada duas vezes', async () => {
    const asaas = adaptador('asaas');
    await cancelarAssinaturaDoCliente({ adaptadores: { asaas } }, tenant, [
      { gateway_payment_ids: { asaas_subscription: 'sub_nova' } },
      { gateway_payment_ids: { asaas_subscription: 'sub_1' } },
    ]);
    expect((asaas.cancelarAssinatura as any).mock.calls.map((c: any[]) => c[0])).toEqual([
      'sub_1',
      'sub_nova',
    ]);
  });
});

describe('exportação: CSV', () => {
  it('célula: vazio para nulo, JSON para objeto, aspas dobradas, ";" e quebra de linha protegidos', () => {
    expect(celulaCsv(null)).toBe('');
    expect(celulaCsv(undefined)).toBe('');
    expect(celulaCsv(12.5)).toBe('12.5');
    expect(celulaCsv(false)).toBe('false');
    expect(celulaCsv({ a: 1 })).toBe('"{""a"":1}"');
    expect(celulaCsv('diz "oi"')).toBe('"diz ""oi"""');
    expect(celulaCsv('a;b')).toBe('"a;b"');
    expect(celulaCsv('linha1\nlinha2')).toBe('"linha1\nlinha2"');
  });

  it('texto que começa como fórmula ganha apóstrofo; número negativo de verdade não', () => {
    expect(celulaCsv('=SOMA(A1:A2)')).toBe("'=SOMA(A1:A2)");
    expect(celulaCsv('+5511999999999')).toBe("'+5511999999999");
    expect(celulaCsv('@usuario')).toBe("'@usuario");
    expect(celulaCsv('-cmd')).toBe("'-cmd");
    expect(celulaCsv(-5)).toBe('-5');
  });

  it('arquivo: BOM, cabeçalho na ordem do catálogo, uma linha por registro, CRLF', () => {
    const csv = montarCsv(
      ['id', 'nome', 'peso'],
      [
        { id: 1, nome: 'Boi A', peso: 480.5 },
        { id: 2, nome: 'Vaca; B', peso: null, extra: 'ignorada' },
      ]
    );
    expect(csv.charCodeAt(0)).toBe(0xfeff);
    expect(csv.slice(1)).toBe('id;nome;peso\r\n1;Boi A;480.5\r\n2;"Vaca; B";\r\n');
  });

  it('a contagem de linhas do CSV bate com a das telas (n registros → n+1 linhas com cabeçalho)', () => {
    const linhas = Array.from({ length: 2140 }, (_, i) => ({ id: i, brinco: `B${i}` }));
    const csv = montarCsv(['id', 'brinco'], linhas);
    expect(csv.trimEnd().split('\r\n').length).toBe(2141);
  });

  it('nome do arquivo: só minúsculas, números e sublinhado, com .csv', () => {
    expect(nomeDoCsv('animais')).toBe('animais.csv');
    expect(nomeDoCsv('Contas Pagar/2')).toBe('contas_pagar_2.csv');
  });

  it('carimbo: aaaammdd-hhmmss em UTC', () => {
    expect(carimboDeArquivo(new Date(Date.UTC(2026, 11, 9, 3, 4, 5)))).toBe('20261209-030405');
  });

  it('LEIA-ME e manifesto apontam tabelas que falharam, sem dizer que está tudo certo', () => {
    const resumo = [
      { tabela: 'animais', linhas: 3 },
      { tabela: 'pesagens', linhas: 0, erro: 'não foi possível ler' },
    ];
    const leia = textoLeiaMe('Fazenda X', new Date(Date.UTC(2026, 11, 9)), resumo);
    expect(leia).toContain('Fazenda X');
    expect(leia).toContain('Linhas no total: 3');
    expect(leia).toContain('ATENÇÃO');
    expect(leia).toContain('pesagens');
    expect(manifestoCsv(resumo)).toContain('pesagens;0;ERRO: não foi possível ler');
    const limpo = textoLeiaMe('Fazenda X', new Date(), [{ tabela: 'animais', linhas: 1 }]);
    expect(limpo).not.toContain('ATENÇÃO');
  });
});
