import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const MIGRATIONS = 'supabase/migrations';
/** Primeira migration em que CURRENT_DATE (dia de Londres) deixou de ser aceito. */
const A_PARTIR_DE = '20270508100000';

describe('travas da rodada 1 dos 30 caminhos', () => {
  it('migration nova não usa CURRENT_DATE: depois das 21h ele já é o dia seguinte no Brasil', () => {
    const erradas = readdirSync(MIGRATIONS)
      .filter((f) => f.endsWith('.sql') && f > `${A_PARTIR_DE}_zzz`)
      .filter((f) => {
        const sql = readFileSync(join(MIGRATIONS, f), 'utf8').replace(/--[^\n]*/g, '');
        return /\bcurrent_date\b|\bnow\(\)\s*::\s*date\b/i.test(sql);
      });
    expect(erradas).toEqual([]);
  });

  it('cartões de uso da assinatura recebem o estado de carregamento e de erro', () => {
    const tela = readFileSync('src/pages/Admin/TenantBilling.tsx', 'utf8');
    const cartoes = tela.match(/<CartaoDeUso[\s\S]*?\/>/g) ?? [];
    expect(cartoes.length).toBeGreaterThan(0);
    for (const cartao of cartoes) {
      expect(cartao).toMatch(/carregando=\{loading( \|\| animais\.carregando)?\}/);
      expect(cartao).toContain('erroCarga');
    }
  });

  it('transferência de estoque não mostra "Valor Total" zerado ao lado do custo estimado', () => {
    const tela = readFileSync('src/components/Forms/MovementForm.tsx', 'utf8');
    const antes = tela.slice(0, tela.indexOf('Valor Total da Movimentação:'));
    const condicao = antes.slice(antes.lastIndexOf('{formData.tipo'));
    expect(condicao).toContain("formData.tipo !== 'out'");
    expect(condicao).toContain("formData.tipo !== 'transfer'");
  });

  it('ordem de serviço já criada como concluída não avisa "aberta"', () => {
    const hook = readFileSync('src/pages/Fleet/hooks/useMaintenanceData.ts', 'utf8');
    expect(hook).not.toMatch(/=== 'completed' && data\?\.id/);
  });

  it('projeção do confinamento usa os animais do lote, não a capacidade do curral', () => {
    const tela = readFileSync('src/components/Forms/ConfinementForm.tsx', 'utf8');
    expect(tela).toContain('ganhoArrobasPorAnimal * (noLote || capacidade)');
  });

  it('gravar pesagem de chegada não recusa animal já pesado no dia', () => {
    const sql = readFileSync(
      join(MIGRATIONS, '20270509100000_chegada_no_mesmo_dia_da_pesagem.sql'),
      'utf8'
    );
    const trecho = sql.slice(sql.indexOf("'Pesagem de chegada — transferência'"));
    expect(trecho).toMatch(/ON CONFLICT \(tenant_id, animal_id, data_pesagem\)[^;]*DO NOTHING/);
  });

  it('horário de agora não vira data pelo fuso de Londres (nem escondido num texto)', () => {
    const novas = readdirSync(MIGRATIONS).filter(
      (n) => n >= '20270509110000' && n.endsWith('.sql')
    );
    expect(novas.length).toBeGreaterThan(0);
    for (const nome of novas) {
      const sql = readFileSync(join(MIGRATIONS, nome), 'utf8').replace(/--.*$/gm, '');
      expect(sql, nome).not.toMatch(/now\(\)\s*::\s*(text|date)/i);
      expect(sql, nome).not.toMatch(/coalesce\(\s*\w*data\w*\s*,\s*now\(\)\s*\)/i);
      expect(sql, nome).not.toMatch(/\w+_em\s*::\s*date/i);
    }
  });

  it('fazenda própria que recebe a transferência não é cadastrada como cliente', () => {
    const tela = readFileSync('src/components/Modals/RomaneioEmbarqueModal.tsx', 'utf8');
    const regra = tela.slice(tela.indexOf('const podeCadastrarComprador'));
    expect(regra.slice(0, regra.indexOf(';'))).toContain('!fazendaDestinoId');
  });
});
