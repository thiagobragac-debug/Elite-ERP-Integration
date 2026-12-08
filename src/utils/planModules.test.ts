import { describe, it, expect } from 'vitest';
import { planoTemModulo } from './planModules';

describe('planoTemModulo', () => {
  const antigo = ['Dashboard', 'Pecuária', 'Pecuária:Animais', 'Estoque'];
  const novo = ['Bovinocultura', 'Bovinocultura:Animais'];

  it('plano antigo (Pecuária) libera Bovinocultura e suas telas', () => {
    expect(planoTemModulo(antigo, 'Bovinocultura')).toBe(true);
    expect(planoTemModulo(antigo, 'Bovinocultura:Animais')).toBe(true);
    expect(planoTemModulo(antigo, 'Bovinocultura:Sanidade')).toBe(false);
  });
  it('plano novo continua funcionando e o nome antigo também', () => {
    expect(planoTemModulo(novo, 'Bovinocultura:Animais')).toBe(true);
    expect(planoTemModulo(novo, 'Pecuária')).toBe(true);
  });
  it('outros módulos não ganham alias', () => {
    expect(planoTemModulo(antigo, 'Estoque')).toBe(true);
    expect(planoTemModulo(antigo, 'Financeiro & Banco')).toBe(false);
  });
});

describe('planoTemModulo: telas com nome diferente e telas novas', () => {
  const plano = [
    'Financeiro & Banco',
    'Financeiro & Banco:Contas Bancárias',
    'Financeiro & Banco:Conciliação Bancária',
    'Financeiro & Banco:Contas a Pagar',
    'Administração',
    'Bovinocultura',
  ];
  it('o nome do menu (singular) casa com o nome gravado no plano', () => {
    expect(planoTemModulo(plano, 'Financeiro & Banco:Contas Bancária')).toBe(true);
    expect(planoTemModulo(plano, 'Financeiro & Banco:Conciliações Bancária')).toBe(true);
  });
  it('tela nova acompanha o módulo-pai quando o plano tem o pai', () => {
    expect(planoTemModulo(plano, 'Financeiro & Banco:Adiantamentos')).toBe(true);
    expect(planoTemModulo(plano, 'Administração:Configuração fiscal')).toBe(true);
    expect(planoTemModulo(plano, 'Bovinocultura:Compras & Entrada')).toBe(true);
  });
  it('tela nova NÃO aparece se o plano não tem o módulo-pai', () => {
    expect(planoTemModulo(plano, 'Mercado:Ofertas por praça')).toBe(false);
  });
  it('tela já catalogada e ausente do plano continua escondida (plano menor por desenho)', () => {
    expect(planoTemModulo(plano, 'Financeiro & Banco:LCDPR')).toBe(false);
  });
});
