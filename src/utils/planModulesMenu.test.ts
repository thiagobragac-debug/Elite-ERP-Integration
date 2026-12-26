import { describe, it, expect } from 'vitest';
import { menuItems } from '../components/Sidebar/Sidebar';
import { SAAS_MODULES } from '../config/saasModules';
import { planoTemModulo } from './planModules';

/**
 * UX-02: percorre o menu e garante que nenhuma tela some de quem pagou o módulo.
 * Tela que o cadastro de planos (SAAS_MODULES) ainda não conhece acompanha o módulo-pai.
 * Esta lista é conferida: tela NOVA no menu que não esteja no catálogo nem aqui reprova o teste,
 * para alguém decidir de propósito (entrar no catálogo = o plano passa a escolher a tela, e planos
 * que já existem deixam de mostrá-la até serem editados).
 */
const ACOMPANHAM_O_MODULO = new Set([
  'Administração:Configuração fiscal',
  'Administração:Integrações',
  'Administração:Contabilidade',
  'Mercado:Cotações',
  'Mercado:Gráficos e médias',
  'Mercado:Ofertas por praça',
  'Mercado:Calculadora de Base',
  'Bovinocultura:Modo Campo',
  'Haras:Painel',
  'Haras:Plantel',
  'Haras:Reprodução',
  'Haras:Potros',
  'Haras:Saúde',
  'Haras:Registros',
  'Máquina & Frota:Máquinas no campo',
  'Estoque:Lotes e validades',
  'Estoque:Requisições de materiais',
  'Estoque:Recebimento de compras',
  'Estoque:Ficha do item',
  'Estoque:Posição em data',
  'Estoque:Rastreabilidade de lote',
  'Financeiro & Banco:Fluxo de Caixa',
  'Financeiro & Banco:Resultado (DRE)',
  'Financeiro & Banco:Adiantamentos',
  'Financeiro & Banco:LCDPR',
]);
// o menu usa o singular; o catálogo, o plural (planModules.ts trata como a mesma tela)
const MESMA_TELA_COM_OUTRO_NOME = new Set([
  'Bovinocultura:Painel do rebanho', // PNL-06: rótulo novo; o id do catálogo segue 'Intelligence Hub'
  'Financeiro & Banco:Contas Bancárias',
  'Financeiro & Banco:Conciliação Bancária',
  'Administração:Painel',
  'Mercado:Painel',
  'Máquina & Frota:Painel',
  'Compra & Cotação:Painel',
  'Venda & CRM:Painel',
  'Estoque:Painel',
  'Financeiro & Banco:Painel',
]);

const telasDoMenu = menuItems.flatMap((m) =>
  (m.subItems ?? []).map((s) => s.plano ?? `${m.title}:${s.title}`)
);
const catalogo = new Set(SAAS_MODULES.flatMap((m) => m.submodules.map((s) => s.id)));

describe('menu × catálogo de planos (UX-02)', () => {
  it('toda tela do menu está no catálogo ou foi declarada como acompanhando o módulo', () => {
    const sem = telasDoMenu.filter(
      (t) => !catalogo.has(t) && !ACOMPANHAM_O_MODULO.has(t) && !MESMA_TELA_COM_OUTRO_NOME.has(t)
    );
    expect(sem).toEqual([]);
  });

  it('a lista acima não guarda tela que saiu do menu', () => {
    const noMenu = new Set(telasDoMenu);
    expect([...ACOMPANHAM_O_MODULO].filter((t) => !noMenu.has(t))).toEqual([]);
  });

  it('plano com o módulo e uma única tela escolhida não esconde as telas que acompanham o módulo', () => {
    const modulos = [...new Set(telasDoMenu.map((t) => t.split(':')[0]))];
    modulos.forEach((mod) => {
      const plano = [mod, ...[...catalogo].filter((c) => c.startsWith(`${mod}:`)).slice(0, 1)];
      telasDoMenu
        .filter((t) => t.startsWith(`${mod}:`))
        .filter((t) => ACOMPANHAM_O_MODULO.has(t))
        .forEach((t) => expect(planoTemModulo(plano, t), `${t} no plano ${plano}`).toBe(true));
    });
  });

  it('critério do relatório: Contas a Pagar liberada mostra Fluxo de Caixa e LCDPR e esconde Contas a Receber', () => {
    const plano = ['Financeiro & Banco', 'Financeiro & Banco:Contas a Pagar'];
    expect(planoTemModulo(plano, 'Financeiro & Banco:Contas a Pagar')).toBe(true);
    expect(planoTemModulo(plano, 'Financeiro & Banco:Fluxo de Caixa')).toBe(true);
    expect(planoTemModulo(plano, 'Financeiro & Banco:LCDPR')).toBe(true);
    expect(planoTemModulo(plano, 'Financeiro & Banco:Contas a Receber')).toBe(false);
  });
});
