import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { COMMANDS } from '../../components/Navigation/CommandPalette';
import { menuItems } from '../../components/Sidebar/Sidebar';
import { SAAS_MODULES } from '../../config/saasModules';

/** Ordem dos módulos pedida pelo usuário (docs/padrao-telas.md, "Ordem dos módulos"). */
const semRepetir = (lista: string[]) => lista.filter((x, i) => x !== lista[i - 1]);

describe('ordem dos módulos', () => {
  it('menu', () => {
    expect(menuItems.map((m) => m.rotulo ?? m.title)).toEqual([
      'Início',
      'Campo',
      'Aprovações',
      'Administração',
      'Mercado',
      'Rebanho',
      'Haras',
      'Máquinas',
      'Estoque',
      'Compras',
      'Vendas',
      'Financeiro',
      'Relatórios',
    ]);
  });

  it('cadastro de planos e módulos extras seguem o menu', () => {
    const doMenu = menuItems.map((m) => m.title);
    const doPlano = SAAS_MODULES.map((m) => m.id);
    expect(doPlano).toEqual(doMenu.filter((t) => doPlano.includes(t)));
  });

  it('busca', () => {
    const modulos = ['Administração', 'Mercado', 'Rebanho', 'Máquinas', 'Estoque', 'Compras'];
    modulos.push('Vendas & CRM', 'Financeiro');
    // as telas que só existem no menu entram no fim, com o id "menu-..."
    const fixos = COMMANDS.filter((c) => !c.id.startsWith('menu-')).map((c) => c.category);
    expect(semRepetir(fixos.filter((c) => modulos.includes(c)))).toEqual(modulos);
  });

  it('permissões do perfil', () => {
    const lista = readFileSync('src/components/Forms/ProfileForm.tsx', 'utf8')
      .split('const MODULES = [')[1]
      .split(/\r?\n\];/)[0];
    const ids = [...lista.matchAll(/\bid: '([a-z]+)/g)].map((m) => m[1]);
    expect(semRepetir(ids)).toEqual([
      'admin',
      'mercado',
      'bovinocultura',
      'haras',
      'frota',
      'logistica',
      'compras',
      'comercial',
      'financeiro',
    ]);
  });

  it('categorias da Central de Relatórios', () => {
    const tela = readFileSync('src/pages/Reports/Reports.tsx', 'utf8');
    const ordem = [
      ...tela.matchAll(/accessibleReports\.some\(\(r\) => r\.category === '(\w+)'\)/g),
    ].map((m) => m[1]);
    expect(ordem).toEqual(['livestock', 'haras', 'fleet', 'supply', 'sales', 'finance', 'gov']);
  });
});
