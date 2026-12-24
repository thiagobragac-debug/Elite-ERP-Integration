import { readFileSync } from 'node:fs';
import { describe, expect, it, vi } from 'vitest';
import { resumoDosRecebidos } from '../../components/AvisoRecebidosSemNota';
import { mensagemErro } from '../../lib/mensagemErro';
import { textoAReceber } from '../../pages/Inventory/recebimentoRegras';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));
vi.mock('../../contexts/TenantContext', () => ({ useTenant: () => ({}) }));
const ler = (a: string) => readFileSync(a, 'utf8').replace(/\r\n/g, '\n');

describe('Lote 14: textos que orientam quem usa', () => {
  it('conferência mostra o que falta, na embalagem do pedido (CMP-05)', () => {
    const item = { quantidade: 10, unidade: 'KG', embalagem_nome: 'saco', embalagem_fator: 25 };
    expect(textoAReceber(item)).toBe('pedido: 10 saco');
    expect(textoAReceber({ ...item, ja_recebido: 100 })).toBe('falta 6 de 10 saco');
    expect(textoAReceber({ ...item, ja_recebido: 300 })).toBe('falta 0 de 10 saco');
  });

  it('o código interno do erro não chega à tela', () => {
    expect(mensagemErro(new Error('CURRAL_COM_TRATO: este curral já tem trato.'))).toBe(
      'este curral já tem trato.'
    );
    expect(mensagemErro({ message: 'Falha de rede' })).toBe('Falha de rede');
    expect(mensagemErro(null)).toBe('erro desconhecido');
  });

  it('recebido sem nota junta os itens de cada descarga, a mais antiga primeiro (EST-05)', () => {
    const base = {
      pedido_id: null,
      data_recebimento: '2026-12-20',
      produto_id: 'p',
      unidade: 'kg',
    };
    expect(
      resumoDosRecebidos([
        {
          ...base,
          recebimento_id: 'b',
          numero_pedido: null,
          dias: 0,
          produto: 'Sal',
          quantidade: 5,
        },
        {
          ...base,
          recebimento_id: 'a',
          numero_pedido: 'PC-1',
          dias: 3,
          produto: 'Milho',
          quantidade: 1500,
        },
        {
          ...base,
          recebimento_id: 'a',
          numero_pedido: 'PC-1',
          dias: 3,
          produto: 'Ureia',
          quantidade: 2.5,
        },
      ])
    ).toEqual([
      'Pedido PC-1, há 3 dias: 1.500 kg de Milho, 2,5 kg de Ureia',
      'Recebimento, hoje: 5 kg de Sal',
    ]);
  });
});

describe('Lote 14: o que não pode voltar', () => {
  it('a auditoria só consulta: não grava em nenhum cadastro (ADM-05)', () => {
    const t = ler('src/pages/Admin/AuditLog.tsx');
    expect(t).not.toMatch(/\.(update|upsert|insert|delete)\(|\.rpc\(/);
    expect(t).toContain('abrirNoModulo');
  });

  it('convite: confere a vaga antes de enviar e ninguém entra em empresa sem aceitar (ADM-03/04)', () => {
    const t = ler('supabase/functions/admin-invite-user/index.ts');
    expect(t.indexOf("rpc('fn_vagas_de_usuario'")).toBeGreaterThan(0);
    expect(t.indexOf("rpc('fn_vagas_de_usuario'")).toBeLessThan(
      t.indexOf('data: convite, error: conviteErr')
    );
    expect(t).toContain('|| !pendente)');
    expect(ler('src/pages/Onboarding/OnboardingWizard.tsx')).toContain('<ConvitesPendentes ativo');
  });

  it('frota: máquina sai pela baixa, com comprador; avisos usam a chave certa (FRO-24/30)', () => {
    expect(ler('src/components/Forms/MachineForm.tsx')).not.toContain("status: 'inactive' })");
    expect(ler('src/pages/Fleet/components/BaixaMaquinaModal.tsx')).toContain('p_comprador_id');
    expect(ler('src/pages/Fleet/hooks/useFleetControls.ts')).not.toContain("'frota-avisos'");
  });

  it('toque positivo sem cobertura pede os dias de gestação (REP-05)', () => {
    expect(ler('src/components/Forms/ReproductionForm.tsx')).toContain(
      'Informe os dias de gestação vistos no toque'
    );
  });
});
