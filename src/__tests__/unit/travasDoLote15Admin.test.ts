import { readFileSync, readdirSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

/** Travas do Lote 15 (financeiro, frota e administração): cada uma vale para o tipo do defeito. */
const ler = (f: string) => readFileSync(f, 'utf8').replace(/\r\n/g, '\n');
const codigo = arquivosDoCodigo('src').filter((f) => !/\.test\./.test(f));

/** Última definição da função nas migrations, só o corpo dela. */
const funcaoAtual = (nome: string) => {
  const pasta = 'supabase/migrations';
  const inicio = new RegExp(`CREATE OR REPLACE FUNCTION (public\\.)?${nome}\\(`, 'i');
  const arquivo = readdirSync(pasta)
    .filter((f) => f.endsWith('.sql'))
    .sort()
    .reverse()
    .find((f) => inicio.test(ler(`${pasta}/${f}`)));
  const texto = ler(`${pasta}/${arquivo}`);
  const resto = texto.slice(texto.search(inicio));
  const marca = resto.match(/AS (\$\w*\$)/)?.[1] ?? '$$';
  const corpo = resto.indexOf(marca) + marca.length;
  return resto.slice(0, resto.indexOf(marca, corpo));
};

describe('campo da tela que ninguém grava', () => {
  const camposIniciais = (arquivo: string) => {
    const bloco = ler(arquivo).match(/const INITIAL_FORM = \{\n([\s\S]*?)\n {2}\};/)?.[1] ?? '';
    return [...bloco.matchAll(/^ {4}(\w+):/gm)].map((m) => m[1]);
  };

  it('cadastro de empresa', () => {
    const quemGrava = ler('src/pages/Admin/CompanyManagement.tsx');
    const gravacao = quemGrava.slice(quemGrava.indexOf('const handleAddCompany'));
    const campos = camposIniciais('src/components/Forms/CompanyForm.tsx');
    expect(campos.length).toBeGreaterThan(20);
    expect(campos.filter((c) => !gravacao.includes(`formData.${c}`))).toEqual([]);
  });

  it('perfil de acesso', () => {
    const quemGrava = ler('src/pages/Admin/UserManagement/hooks/useUserManagementState.tsx');
    const campos = camposIniciais('src/components/Forms/ProfileForm.tsx');
    expect(campos).toContain('permissoes');
    expect(campos.filter((c) => !quemGrava.includes(`${c}: data.${c}`))).toEqual([]);
  });

  it('regra de aprovação manda uma faixa, que é o que o banco guarda', () => {
    expect(ler('src/pages/Admin/ApprovalCenter.tsx')).not.toContain('conditions');
  });
});

describe('mês fechado', () => {
  it('só o servidor muda a situação ou o motivo do mês', () => {
    const fora = codigo.filter((f) =>
      /from\('periodos_contabeis'\)\s*\.(update|insert|upsert)\([^)]*(status: *'(?!ABERTO')|reaberto|motivo)/.test(
        ler(f)
      )
    );
    expect(fora).toEqual([]);
  });

  it('a tela decide pelo dia de Brasília, não pelo relógio do aparelho', () => {
    expect(ler('src/pages/Admin/PeriodManagementTab.tsx')).not.toMatch(/new Date\(\)\s*[<>]/);
  });
});

describe('contas do servidor', () => {
  it('DRE por centro aceita o grupo em todas as partes', () => {
    const linhas = funcaoAtual('financeiro_dre')
      .split('\n')
      .filter((l) => /v_cc\b/.test(l) && /[^:]=\s*v_cc\b/.test(l));
    expect(linhas).toEqual([]);
  });

  it('indicador da frota não usa a leitura suspeita do checklist', () => {
    const corpo = funcaoAtual('frota_indicadores');
    const consultas = corpo.match(/FROM (public\.)?frota_checklists[\s\S]*?(UNION|\)|;)/gi) ?? [];
    const comMedidor = consultas.filter((c) => /leitura_medidor/i.test(c));
    expect(comMedidor.length).toBeGreaterThan(0);
    expect(comMedidor.filter((c) => !/leitura_suspeita/i.test(c))).toEqual([]);
  });
});

describe('botão de quem não tem permissão', () => {
  it.each([
    ['src/pages/Fleet/components/Freights.tsx', 'frota_fretes'],
    ['src/components/Frete/FreteVinculado.tsx', 'frota_fretes'],
    ['src/pages/Fleet/components/PumpClosing.tsx', 'frota_bomba'],
    ['src/pages/Fleet/components/DieselReceiptPanel.tsx', 'frota_bomba'],
  ])('%s confere %s, como o servidor', (arquivo, modulo) => {
    expect(ler(arquivo)).toContain(`can('${modulo}', 'write')`);
  });
});

describe('número da tela igual ao do servidor', () => {
  it('usuários da assinatura: só os ativos, sem o suporte', () => {
    const t = ler('src/pages/Admin/TenantBilling.tsx');
    const consulta = t.slice(t.indexOf("from('profiles_view')")).split(';')[0];
    expect(consulta).toContain(".eq('status', 'active')");
    expect(consulta).toContain('base_role.neq.SAAS_ADMIN');
  });

  it('cartão não desenha histórico inventado a partir do valor de hoje', () => {
    const fora = codigo.filter(
      (f) =>
        /pages[\\/]Admin[\\/]UserManagement/.test(f) &&
        /value: Math\.(round|max)\([^)]*\*\s*0?\.\d/.test(ler(f))
    );
    expect(fora).toEqual([]);
  });
});
