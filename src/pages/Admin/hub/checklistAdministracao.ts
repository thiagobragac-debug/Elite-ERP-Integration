// ADM-12: o checklist do hub lê o que a aba Segurança grava (tenant_security_settings) e fatos do banco.
import { concordar } from '../../../lib/concordar';
import { perfilTemAcessoTotal } from '../../../utils/permissoesPerfil';

export interface ItemChecklist {
  id: string;
  label: string;
  status: 'active' | 'warning';
  desc: string;
  /** Tela onde se resolve. */
  to: string;
}

interface EntradasChecklist {
  seguranca: Record<string, boolean | null> | null;
  usuariosAtivos: number;
  usuariosComMfa: number;
  perfis: { permissoes: unknown }[];
  /** Último mês contábil fechado ("MM/AAAA") ou null. */
  ultimoMesFechado: string | null;
}

export function montarChecklist(e: EntradasChecklist): ItemChecklist[] {
  const s = e.seguranca ?? {};
  // Mesmos padrões da aba Segurança quando a linha ainda não existe.
  const ligado = (campo: string, padrao: boolean) => (s[campo] ?? padrao) === true;
  const cobertura =
    e.usuariosAtivos > 0 ? Math.round((e.usuariosComMfa / e.usuariosAtivos) * 100) : 0;
  const acessoTotal = e.perfis.filter((p) => perfilTemAcessoTotal(p.permissoes)).length;
  const aba = '/admin/usuarios';

  return [
    {
      id: 'mfa',
      label: 'Verificação em duas etapas',
      status: ligado('mfa_required', false) ? 'active' : 'warning',
      desc: concordar(
        `${ligado('mfa_required', false) ? 'Obrigatória para administradores' : 'Não obrigatória'} · ${e.usuariosComMfa} de ${e.usuariosAtivos} usuário(s) com 2FA (${cobertura}%)`
      ),
      to: aba,
    },
    {
      id: 'senha',
      label: 'Política de senhas fortes',
      status: ligado('min_8_chars', true) && ligado('special_chars', true) ? 'active' : 'warning',
      desc:
        ligado('min_8_chars', true) && ligado('special_chars', true)
          ? '8+ caracteres e caractere especial'
          : 'Regras de senha afrouxadas',
      to: aba,
    },
    {
      id: 'tentativas',
      label: 'Bloqueio por tentativas erradas',
      status: ligado('block_3_attempts', true) ? 'active' : 'warning',
      desc: ligado('block_3_attempts', true) ? 'Ativo' : 'Desligado',
      to: aba,
    },
    {
      id: 'inatividade',
      label: 'Saída por inatividade',
      status: ligado('inactivity_30m', true) ? 'active' : 'warning',
      desc: ligado('inactivity_30m', true) ? 'Ativa' : 'Desligada',
      to: aba,
    },
    {
      id: 'sessoes',
      label: 'Sessão única por usuário',
      status: ligado('multi_device', true) ? 'warning' : 'active',
      desc: ligado('multi_device', true)
        ? 'Vários aparelhos ao mesmo tempo são permitidos'
        : 'Uma sessão por usuário',
      to: aba,
    },
    {
      id: 'acesso-total',
      label: 'Perfis com acesso total',
      status: acessoTotal <= 1 ? 'active' : 'warning',
      desc:
        acessoTotal === 0
          ? 'Nenhum perfil com acesso total'
          : concordar(`${acessoTotal} perfil(is) com acesso total: confira quem usa`),
      to: aba,
    },
    {
      id: 'periodo',
      label: 'Fechamento contábil',
      status: e.ultimoMesFechado ? 'active' : 'warning',
      desc: e.ultimoMesFechado
        ? `Último mês fechado: ${e.ultimoMesFechado}`
        : 'Nenhum mês fechado ainda',
      to: '/admin/configuracoes',
    },
  ];
}
