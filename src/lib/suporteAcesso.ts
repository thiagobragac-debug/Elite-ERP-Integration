import { supabase } from './supabase';
import { mensagemAmigavel } from '../utils/erros';
import {
  acessoExpirado,
  gravarAcessoSuporte,
  lerAcessoSuporte,
  limparAcessoSuporte,
  type AcessoSuporte,
} from '../utils/suporteAcesso';

/**
 * Pede ao servidor para abrir o acesso do suporte à conta do cliente. O servidor confere que quem chama é
 * super admin, exige o motivo, grava a trilha e devolve o prazo. Só depois o acesso é guardado no navegador.
 */
export async function iniciarAcessoSuporte(
  tenantId: string,
  motivo: string
): Promise<AcessoSuporte> {
  const { data, error } = await supabase.rpc('fn_suporte_iniciar_acesso', {
    p_tenant_id: tenantId,
    p_motivo: motivo.trim(),
  });
  if (error) {
    throw error;
  }
  const r = data as { tenant_nome?: string; inicio: string; expira_em: string };
  const acesso: AcessoSuporte = {
    tenantId,
    tenantNome: r.tenant_nome ?? '',
    inicio: r.inicio,
    expiraEm: r.expira_em,
  };
  gravarAcessoSuporte(acesso);
  return acesso;
}

/**
 * Sai do modo suporte: registra o fim no servidor e limpa o navegador. Se o registro falhar (rede), o
 * acesso é limpo do mesmo jeito: sair nunca pode travar.
 */
export async function encerrarAcessoSuporte(
  origem: 'manual' | 'expirado' = 'manual'
): Promise<void> {
  const acesso = lerAcessoSuporte();
  limparAcessoSuporte();
  if (!acesso) {
    return;
  }
  try {
    await supabase.rpc('fn_suporte_encerrar_acesso', {
      p_tenant_id: acesso.tenantId,
      p_origem: origem,
    });
  } catch (e) {
    console.warn('[suporte] não foi possível registrar o fim do acesso', e);
  }
}

/** Quanto esperar o servidor registrar o fim antes de sair do mesmo jeito. */
export const ESPERA_MAXIMA_SAIDA_MS = 3000;

/**
 * Sai do modo suporte e volta ao painel do dono. A saída não depende do servidor: o acesso já foi limpo
 * do navegador e, se o registro demorar mais que a espera máxima, a página sai assim mesmo.
 */
export async function sairDoModoSuporte(origem: 'manual' | 'expirado' = 'manual'): Promise<void> {
  await Promise.race([
    encerrarAcessoSuporte(origem),
    new Promise<void>((resolve) => {
      setTimeout(resolve, ESPERA_MAXIMA_SAIDA_MS);
    }),
  ]);
  window.location.replace('/saas/tenants');
}

/**
 * Confere com o servidor se o acesso guardado no navegador ainda vale (o RLS só libera o cliente de uma sessão
 * vigente). Só `false` explícito derruba o acesso: se a consulta falhar (rede), segue como está e o servidor
 * continua negando o que não for permitido.
 */
export async function acessoSuporteVigenteNoServidor(tenantId: string): Promise<boolean> {
  try {
    const { data, error } = await supabase.rpc('fn_suporte_sessao_vigente', {
      p_tenant_id: tenantId,
    });
    if (error) {
      return true;
    }
    return data !== false;
  } catch {
    return true;
  }
}

/**
 * Convida o interessado como administrador de uma base de demonstração recém-criada. A função de convite grava
 * com a chave de serviço, então o servidor exige uma sessão de suporte vigente para a empresa: abre uma curta
 * (o motivo fica na trilha), convida e fecha em seguida. Nunca lança: devolve o motivo da falha para a tela
 * avisar sem desfazer a demonstração, que já foi criada.
 */
export async function convidarAdminDaDemo(
  tenantId: string,
  email: string,
  nomeDaBase: string
): Promise<{ ok: true } | { ok: false; mensagem: string }> {
  const atual = lerAcessoSuporte();
  const jaTemAcesso = !!atual && atual.tenantId === tenantId && !acessoExpirado(atual);
  let abriu = false;
  try {
    if (!jaTemAcesso) {
      const { error: abrirErro } = await supabase.rpc('fn_suporte_iniciar_acesso', {
        p_tenant_id: tenantId,
        p_motivo: 'Convite do interessado como administrador da base de demonstração',
      });
      if (abrirErro) {
        throw abrirErro;
      }
      abriu = true;
      if (atual) {
        limparAcessoSuporte();
      }
    }
    const { data: resp, error } = await supabase.functions.invoke('admin-invite-user', {
      body: {
        email: email.trim().toLowerCase(),
        tenant_id: tenantId,
        full_name: `Administrador da demo ${nomeDaBase.trim()}`,
        role: 'ADMIN',
      },
    });
    let mensagem = (resp as { error?: string } | null)?.error;
    if (error && !mensagem) {
      try {
        mensagem = (await (error as any).context?.json?.())?.error;
      } catch {
        mensagem = undefined;
      }
      mensagem = mensagem || mensagemAmigavel(error);
    }
    if (mensagem) {
      return { ok: false, mensagem };
    }
    return { ok: true };
  } catch (e) {
    return { ok: false, mensagem: mensagemAmigavel(e) };
  } finally {
    if (abriu) {
      await supabase
        .rpc('fn_suporte_encerrar_acesso', { p_tenant_id: tenantId, p_origem: 'manual' })
        .then(undefined, () => null);
    }
  }
}

/**
 * Redefine a verificação em duas etapas de uma pessoa de um cliente pelo painel do dono. O servidor só deixa
 * o super admin mexer em um cliente com acesso de suporte vigente: se não houver um para este cliente neste
 * navegador, abre um acesso curto (com o motivo, que o cliente vê), redefine e fecha o acesso em seguida.
 * Abrir um acesso novo fecha o anterior no servidor; nesse caso o acesso guardado no navegador é limpo.
 */
export async function redefinirMfaComoSuporte(
  tenantId: string,
  userId: string,
  motivo: string
): Promise<void> {
  const atual = lerAcessoSuporte();
  const jaTemAcesso = !!atual && atual.tenantId === tenantId && !acessoExpirado(atual);
  let abriu = false;
  try {
    if (!jaTemAcesso) {
      const { error: abrirErro } = await supabase.rpc('fn_suporte_iniciar_acesso', {
        p_tenant_id: tenantId,
        p_motivo: `Redefinir verificação em duas etapas: ${motivo.trim()}`,
      });
      if (abrirErro) {
        throw abrirErro;
      }
      abriu = true;
      if (atual) {
        limparAcessoSuporte();
      }
    }
    const { error } = await supabase.rpc('saas_redefinir_mfa_usuario', {
      p_tenant_id: tenantId,
      p_user_id: userId,
    });
    if (error) {
      throw error;
    }
  } finally {
    if (abriu) {
      await supabase.rpc('fn_suporte_encerrar_acesso', {
        p_tenant_id: tenantId,
        p_origem: 'manual',
      });
    }
  }
}
