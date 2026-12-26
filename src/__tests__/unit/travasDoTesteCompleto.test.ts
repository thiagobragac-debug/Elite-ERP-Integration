import { readFileSync, readdirSync } from 'node:fs';
import { describe, expect, it, vi } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));

import { valorAMercado } from '../../lib/marketIndicators';
import { traduzErroVendas } from '../../lib/vendasErros';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { traduzMensagemTecnica } from '../../lib/erroGlobal';
import { classifyError } from '../../lib/offlineJobs';
import { textoDaSituacao } from '../../components/OfflineSync/textoDaSituacao';
import { descontoQueFalta } from '../../pages/Purchasing/utils/descontoDoPedido';
import { moedaDoContrato, valorNaMoeda } from '../../utils/contratoObjeto';
import { numerosEmPortugues } from '../../utils/numerosEmPortugues';
import { placaValida } from '../../utils/placa';

const telas = arquivosDoCodigo('src').filter((a) => a.endsWith('.tsx') && !/\.test\./.test(a));
const ler = (a: string) => readFileSync(a, 'utf8');

/** Corpo vigente da função: o da última migration que a recria. */
const funcaoVigente = (nome: string): string => {
  const arq = readdirSync('supabase/migrations')
    .sort()
    .reverse()
    .find((m) => ler(`supabase/migrations/${m}`).includes(`FUNCTION public.${nome}(`));
  const texto = ler(`supabase/migrations/${arq}`);
  return texto.slice(texto.lastIndexOf(`FUNCTION public.${nome}(`));
};

// Falhas do teste completo de 24/12/2026 (T-01 a T-29).
describe('travas do teste completo', () => {
  it('T-06: a DRE desconta a devolução de venda e o custo do que voltou', () => {
    const dre = funcaoVigente('financeiro_dre');
    expect(dre).toContain("'Devoluções de venda'");
    expect(dre).toContain("m.origem IN ('VENDA', 'DEVOLUCAO_VENDA')");
  });

  it('T-07: valor de contrato sai na moeda do contrato', () => {
    expect(moedaDoContrato({ moeda: 'USD' })).toBe('USD');
    expect(moedaDoContrato({ moeda: null })).toBe('BRL');
    expect(valorNaMoeda(1000, 'USD')).toMatch(/US\$\s?1\.000,00/);
    expect(ler('src/pages/Sales/components/ContractExecutionModal.tsx')).not.toMatch(
      /R\$ \$?\{num\((valorContrato|programado|precoMedio)\)/
    );
  });

  it('T-10: o limite de animais do plano põe os envios simultâneos em fila', () => {
    expect(funcaoVigente('enforce_tenant_animal_limit')).toContain('pg_advisory_xact_lock');
  });

  it('T-16: o desconto do pedido chega na nota, sem repetir no recebimento parcial', () => {
    expect(descontoQueFalta('1.5', [])).toBe(1.5);
    expect(descontoQueFalta(100, [{ desconto: 60 }, { desconto: null }])).toBe(40);
    expect(descontoQueFalta(100, [{ desconto: 130 }])).toBe(0);
  });

  it('T-17: a devolução de venda reconhece o mesmo envio repetido', () => {
    expect(funcaoVigente('registrar_devolucao_venda')).toContain('d.devolucao = p_chave');
    expect(ler('src/pages/Sales/components/NotaDocumentoModais.tsx')).toContain('p_chave:');
  });

  it('T-20: a mercado conta só o que falta fixar e soma o diferencial', () => {
    expect(valorAMercado(400, '@', 'Boi gordo', 300, -15.5)?.valor).toBe(113_800);
    expect(valorAMercado(0, '@', 'Boi gordo', 300, -15.5)).toBeNull();
  });

  it('demora do servidor nunca aparece em inglês nem como falta de sinal', () => {
    const erro = 'canceling statement due to statement timeout';
    for (const texto of [
      traduzErroVendas({ code: '57014', message: erro }),
      traduzErroEstoque(erro),
      traduzMensagemTecnica(`Erro ao salvar: ${erro}`),
    ]) {
      expect(texto).toMatch(/servidor demorou/);
      expect(texto).not.toMatch(/statement/);
    }
    expect(textoDaSituacao(false, 0, 0, true)).toBe('O servidor está demorando para responder.');
    expect(textoDaSituacao(false, 2, 0, true)).toMatch(
      /demorando.*2 lançamentos aguardando envio\./
    );
  });

  it('T-05: lançamento de campo cancelado por demora fica na fila, não é dado como recusado', () => {
    const demora = { code: '57014', message: 'canceling statement due to statement timeout' };
    expect(classifyError(demora)).toBe('network');
    expect(classifyError({ code: '23514', message: 'peso inválido' })).toBe('rejected');
  });

  it('T-26: número do banco no meio da frase sai no padrão brasileiro', () => {
    expect(numerosEmPortugues('Milho: quantidade 2000.0000 > pedido 1500.5000')).toBe(
      'Milho: quantidade 2.000 > pedido 1.500,5'
    );
    expect(numerosEmPortugues('NF 1.234,50 de 24.12.2026')).toBe('NF 1.234,50 de 24.12.2026');
  });

  it('T-27: placa', () => {
    expect(['ABC1D23', 'abc-1234', '', null].every(placaValida)).toBe(true);
    expect(['XX', 'ABC12345', '1234ABC'].some(placaValida)).toBe(false);
  });

  it('T-22: nenhuma tela inventa o local de um item', () => {
    expect(telas.filter((a) => /\|\| '(Almoxarifado Geral|Sede)'/.test(ler(a)))).toEqual([]);
  });

  it(
    'T-22: o banco também não inventa: o último padrão do local do insumo é vazio',
    { timeout: 30_000 },
    () => {
      const mudancas = readdirSync('supabase/migrations')
        .sort()
        .flatMap((m) => [
          ...ler(`supabase/migrations/${m}`).matchAll(
            /alter table (?:only )?public\.produtos alter column localizacao (drop|set) default/gi
          ),
        ]);
      expect(mudancas.at(-1)?.[1].toLowerCase()).toBe('drop');
    }
  );

  it('T-23: com mais de um depósito, nenhum formulário escolhe o primeiro da lista', () => {
    expect(telas.filter((a) => /deposito_id: depositos\[0\]/.test(ler(a)))).toEqual([]);
  });

  it('T-25: nenhum cartão traz variação escrita à mão', () => {
    expect(telas.filter((a) => /change="[+-]?\d[\d.,]*%"/.test(ler(a)))).toEqual([]);
  });

  it('T-29: janela que cobre a tela se anuncia como janela', () => {
    // a lista de opções de um campo e a página de escolha de perfil não são janelas
    const naoSaoJanelas = /CampoCombobox|RoleSelector/;
    const semNome = telas.filter((a) => {
      if (naoSaoJanelas.test(a)) {
        return false;
      }
      const t = ler(a);
      return /position: 'fixed',\s+inset: 0,/.test(t) && !/role="(alert)?dialog"/.test(t);
    });
    expect(semNome).toEqual([]);
  });

  it('T-29: rótulo do cadastro da fazenda está ligado ao campo', () => {
    const t = ler('src/components/Forms/FarmForm.tsx');
    const ids = new Set([...t.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
    const alvos = [...t.matchAll(/htmlFor="([^"]+)"/g)].map((m) => m[1]);
    expect(alvos.length).toBeGreaterThan(20);
    expect(alvos.filter((x) => !ids.has(x))).toEqual([]);
  });

  it('nenhum teste usa comando que o Node 20 do GitHub não tem', { timeout: 30_000 }, () => {
    const testes = readdirSync('src', { recursive: true, encoding: 'utf8' })
      .filter((a) => /\.test\.tsx?$/.test(a))
      .map((a) => `src/${a}`);
    expect(testes.length).toBeGreaterThan(300);
    expect(testes.filter((a) => /import \{[^}]*\bglobSync\b[^}]*\} from/.test(ler(a)))).toEqual([]);
  });
});
