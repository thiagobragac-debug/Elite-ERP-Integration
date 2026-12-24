import { describe, expect, it } from 'vitest';
import { ehPerfilDeCampo, filtrarMenuPorAcesso } from './menuAcesso';
import { menuItems } from '../components/Sidebar/Sidebar';

/** UX-04: menu pela função de cada um. */
const acesso =
  (le: RegExp, escreve = le) =>
  (mod: string, acao = 'read') =>
    acao === 'read' ? le.test(mod) : acao === 'write' && escreve.test(mod);
const menu = (can: ReturnType<typeof acesso>, tenant: unknown = null) =>
  filtrarMenuPorAcesso(menuItems as never[], { can, tenant } as never) as {
    title: string;
    subItems?: { title: string }[];
  }[];
const doCampo = (itens: ReturnType<typeof menu>) =>
  itens.find((i) => i.title === 'Campo')?.subItems?.map((s) => s.title) ?? [];

describe('grupo Campo do menu', () => {
  const capataz = acesso(/^(bovinocultura|logistica|frota)/);

  it('capataz tem as sete tarefas do dia a um toque', () => {
    expect(doCampo(menu(capataz))).toEqual(
      expect.arrayContaining([
        'Pesar',
        'Manejo (vacina e remédio)',
        'Nasceu',
        'Morreu',
        'Mudar lote',
        'Trato',
        'Abastecer',
      ])
    );
  });

  it('quem não lança no curral não vê atalho que daria em tela proibida', () => {
    expect(doCampo(menu(acesso(/^bovinocultura/, /^$/)))).not.toContain('Pesar');
    expect(menu(acesso(/^financeiro/)).map((i) => i.title)).not.toContain('Campo');
  });

  it('plano sem Máquinas esconde o Abastecer e mantém o resto', () => {
    const tenant = { plano: 'BASICO', plan_details: { modules: ['Bovinocultura'] } };
    const tarefas = doCampo(menu(capataz, tenant));
    expect(tarefas).not.toContain('Abastecer');
    expect(tarefas).toContain('Pesar');
  });
});

describe('quem abre direto no Modo Campo', () => {
  it('sim para o capataz; não para dono, financeiro ou só leitura', () => {
    expect(ehPerfilDeCampo(acesso(/^(bovinocultura|logistica)/))).toBe(true);
    expect(ehPerfilDeCampo(() => true)).toBe(false);
    expect(ehPerfilDeCampo(acesso(/^financeiro/))).toBe(false);
    expect(ehPerfilDeCampo(acesso(/^bovinocultura/, /^$/))).toBe(false);
  });
});
