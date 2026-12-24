import { concordar } from '../../../lib/concordar';
import React, { useCallback, useEffect, useState } from 'react';
import { Building2, KeyRound, Monitor, ShieldCheck } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { senhaAtualConfere } from '../../../lib/verificarSenhaAtual';
import { useAuth } from '../../../contexts/AuthContext';
import { useTenant } from '../../../contexts/TenantContext';
import { useExigenciaMfa } from '../../../hooks/useExigenciaMfa';
import { AtivarMfa } from '../../../components/Seguranca/AtivarMfa';
import { CodigosRecuperacao } from '../../../components/Seguranca/CodigosRecuperacao';
import { CHAVE_ORGANIZACAO_ESCOLHIDA } from '../../../components/Guards/ContaGuard';
import { podeDesativarMfa } from '../../../utils/acessoMfa';
import {
  POLITICA_SENHA_PADRAO,
  descreverPolitica,
  normalizarPolitica,
  validarSenha,
  type PoliticaSenha,
} from '../../../utils/senha';
import { nomeDoDispositivo } from '../../../utils/dispositivo';
import { MeusDadosLgpd } from '../../../components/Lgpd/MeusDadosLgpd';

// Meu Perfil › Segurança: trocar senha, verificação em duas etapas, sessões abertas, últimas ações
// e organizações. Tudo é real: nada aqui é simulado.

interface Sessao {
  id: string;
  user_agent: string | null;
  ip: string | null;
  criada_em: string;
  ultimo_uso: string;
  atual: boolean;
}
interface Organizacao {
  tenant_id: string;
  nome: string;
  role: string;
  atual: boolean;
}
interface Acao {
  id: string;
  action: string | null;
  description: string | null;
  created_at: string;
}

const dataHora = (iso?: string | null) => (iso ? new Date(iso).toLocaleString('pt-BR') : '—');

export const SegurancaPerfil: React.FC = () => {
  const { user } = useAuth();
  const { userProfile } = useTenant();
  const { temFator, organizacaoExige, recarregar } = useExigenciaMfa();

  // ── senha ──
  const [politica, setPolitica] = useState<PoliticaSenha>(POLITICA_SENHA_PADRAO);
  const [atual, setAtual] = useState('');
  const [nova, setNova] = useState('');
  const [confirma, setConfirma] = useState('');
  const [erroSenha, setErroSenha] = useState<string | null>(null);
  const [trocando, setTrocando] = useState(false);

  // ── MFA ──
  const [modoMfa, setModoMfa] = useState<'nenhum' | 'ativar' | 'codigos' | 'desativar'>('nenhum');
  const [restantes, setRestantes] = useState<number | null>(null);
  const [novosCodigos, setNovosCodigos] = useState<string[]>([]);
  const [codigoDesativar, setCodigoDesativar] = useState('');
  const [erroMfa, setErroMfa] = useState<string | null>(null);
  const [ocupadoMfa, setOcupadoMfa] = useState(false);

  // ── sessões, ações, organizações ──
  const [sessoes, setSessoes] = useState<Sessao[]>([]);
  const [acoes, setAcoes] = useState<Acao[]>([]);
  const [ultimoAcesso, setUltimoAcesso] = useState<string | null>(null);
  const [orgs, setOrgs] = useState<Organizacao[]>([]);

  const carregarMfa = useCallback(async () => {
    const { data } = await supabase.rpc('mfa_codigos_restantes');
    setRestantes(typeof data === 'number' ? data : 0);
  }, []);

  const carregarSessoes = useCallback(async () => {
    const { data } = await supabase.rpc('minhas_sessoes');
    setSessoes((data as Sessao[]) ?? []);
  }, []);

  useEffect(() => {
    void supabase.rpc('politica_senha_do_meu_tenant').then(({ data }) => {
      if (data) {
        setPolitica(normalizarPolitica(data));
      }
    });
    void supabase.auth
      .getUser()
      .then(({ data }) => setUltimoAcesso(data.user?.last_sign_in_at ?? null));
    void supabase
      .rpc('minhas_organizacoes')
      .then(({ data }) => setOrgs((data as Organizacao[]) ?? []));
    void supabase.rpc('minhas_sessoes').then(({ data }) => setSessoes((data as Sessao[]) ?? []));
    void supabase
      .rpc('mfa_codigos_restantes')
      .then(({ data }) => setRestantes(typeof data === 'number' ? data : 0));
    if (user?.id) {
      void supabase
        .from('audit_logs')
        .select('id, action, description, created_at')
        .eq('user_id', user.id)
        .order('created_at', { ascending: false })
        .limit(20)
        .then(({ data }) => setAcoes((data as Acao[]) ?? []));
    }
  }, [user?.id, temFator]);

  const trocarSenha = async (e: React.FormEvent) => {
    e.preventDefault();
    setErroSenha(null);
    const email = userProfile?.email ?? user?.email;
    if (!email) {
      setErroSenha('Não foi possível identificar o seu e-mail. Entre de novo.');
      return;
    }
    const problemas = validarSenha(nova, politica);
    if (problemas.length > 0) {
      setErroSenha(problemas.join(' '));
      return;
    }
    if (nova !== confirma) {
      setErroSenha('A confirmação não confere com a nova senha.');
      return;
    }
    if (nova === atual) {
      setErroSenha('A nova senha precisa ser diferente da atual.');
      return;
    }
    setTrocando(true);
    try {
      if (!(await senhaAtualConfere(email, atual))) {
        setErroSenha('A senha atual está incorreta.');
        return;
      }
      const { error } = await supabase.auth.updateUser({ password: nova });
      if (error) {
        setErroSenha(
          /same|different/i.test(error.message)
            ? 'A nova senha precisa ser diferente da atual.'
            : 'Não foi possível trocar a senha agora. Tente de novo.'
        );
        return;
      }
      setAtual('');
      setNova('');
      setConfirma('');
      // Quem trocou a senha por achar que ela vazou não pode ficar com outros aparelhos abertos.
      await supabase.rpc('encerrar_outras_sessoes');
      void carregarSessoes();
      toast.success('Senha alterada. Os outros aparelhos foram desconectados.');
    } finally {
      setTrocando(false);
    }
  };

  const gerarCodigos = async () => {
    setOcupadoMfa(true);
    setErroMfa(null);
    const { data, error } = await supabase.rpc('mfa_gerar_codigos_recuperacao');
    setOcupadoMfa(false);
    if (error) {
      setErroMfa(error.message);
      return;
    }
    setNovosCodigos((data as string[]) ?? []);
    setModoMfa('codigos');
  };

  const desativarMfa = async () => {
    if (codigoDesativar.length !== 6) {
      return;
    }
    setOcupadoMfa(true);
    setErroMfa(null);
    try {
      const { data: fatores } = await supabase.auth.mfa.listFactors();
      const fator = fatores?.totp?.find((f) => f.status === 'verified');
      if (!fator) {
        setModoMfa('nenhum');
        await recarregar();
        return;
      }
      const { data: desafio, error: e1 } = await supabase.auth.mfa.challenge({
        factorId: fator.id,
      });
      if (e1) {
        throw e1;
      }
      const { error: e2 } = await supabase.auth.mfa.verify({
        factorId: fator.id,
        challengeId: desafio.id,
        code: codigoDesativar,
      });
      if (e2) {
        throw e2;
      }
      for (const f of fatores?.all ?? []) {
        const { error } = await supabase.auth.mfa.unenroll({ factorId: f.id });
        if (error) {
          throw error;
        }
      }
      await supabase.auth.refreshSession();
      setCodigoDesativar('');
      setModoMfa('nenhum');
      await recarregar();
      await carregarMfa();
      toast.success('Verificação em duas etapas desativada.');
    } catch (e: any) {
      setErroMfa(
        /invalid|expired/i.test(e?.message ?? '')
          ? 'Código incorreto ou vencido. Use o código mais recente do aplicativo.'
          : e?.message || 'Não foi possível desativar.'
      );
    } finally {
      setOcupadoMfa(false);
    }
  };

  const encerrarOutras = async () => {
    const { data, error } = await supabase.rpc('encerrar_outras_sessoes');
    if (error) {
      toast.error('Não foi possível encerrar as outras sessões.');
      return;
    }
    toast.success(
      Number(data) > 0
        ? concordar(`${data} sessão(ões) encerrada(s).`)
        : 'Não havia outras sessões abertas.'
    );
    void carregarSessoes();
  };

  const abrirOrganizacao = async (o: Organizacao) => {
    if (o.atual || !user) {
      return;
    }
    const { error } = await supabase.rpc('trocar_organizacao', { p_tenant: o.tenant_id });
    if (error) {
      toast.error(error.message || 'Não foi possível abrir essa organização.');
      return;
    }
    sessionStorage.setItem(CHAVE_ORGANIZACAO_ESCOLHIDA, user.id);
    window.location.assign('/');
  };

  const podeDesativar = podeDesativarMfa(userProfile?.role, organizacaoExige);

  return (
    <div className="seg-perfil">
      {/* Senha */}
      <section className="seg-bloco">
        <h4>
          <KeyRound size={16} /> Trocar senha
        </h4>
        <form onSubmit={trocarSenha} className="seg-form">
          <input
            type="password"
            autoComplete="current-password"
            placeholder="Senha atual"
            aria-label="Senha atual"
            value={atual}
            onChange={(e) => setAtual(e.target.value)}
          />
          <input
            type="password"
            autoComplete="new-password"
            placeholder="Nova senha"
            aria-label="Nova senha"
            value={nova}
            onChange={(e) => setNova(e.target.value)}
          />
          <input
            type="password"
            autoComplete="new-password"
            placeholder="Repita a nova senha"
            aria-label="Repita a nova senha"
            value={confirma}
            onChange={(e) => setConfirma(e.target.value)}
          />
          <small>A senha precisa ter {descreverPolitica(politica)}.</small>
          {erroSenha && (
            <div role="alert" className="seg-erro">
              {erroSenha}
            </div>
          )}
          <button type="submit" className="primary-btn" disabled={trocando || !atual || !nova}>
            {trocando ? 'Salvando…' : 'Trocar senha'}
          </button>
        </form>
      </section>

      {/* Verificação em duas etapas */}
      <section className="seg-bloco">
        <h4>
          <ShieldCheck size={16} /> Verificação em duas etapas
        </h4>
        {modoMfa === 'ativar' ? (
          <AtivarMfa
            onConcluido={() => {
              setModoMfa('nenhum');
              void recarregar();
              void carregarMfa();
            }}
            onCancelar={() => setModoMfa('nenhum')}
          />
        ) : modoMfa === 'codigos' ? (
          <CodigosRecuperacao
            codigos={novosCodigos}
            rotuloConfirmar="Concluir"
            onConfirmar={() => {
              setNovosCodigos([]);
              setModoMfa('nenhum');
              void carregarMfa();
            }}
          />
        ) : modoMfa === 'desativar' ? (
          <div className="seg-form">
            <p>Para desativar, digite o código de 6 números que o aplicativo mostra agora.</p>
            <input
              inputMode="numeric"
              maxLength={6}
              placeholder="000000"
              aria-label="Código de 6 dígitos"
              value={codigoDesativar}
              onChange={(e) => setCodigoDesativar(e.target.value.replace(/\D/g, ''))}
            />
            {erroMfa && (
              <div role="alert" className="seg-erro">
                {erroMfa}
              </div>
            )}
            <div className="seg-linha">
              <button
                type="button"
                className="primary-btn"
                onClick={() => void desativarMfa()}
                disabled={ocupadoMfa || codigoDesativar.length !== 6}
              >
                Desativar
              </button>
              <button type="button" className="seg-sec" onClick={() => setModoMfa('nenhum')}>
                Cancelar
              </button>
            </div>
          </div>
        ) : temFator ? (
          <div className="seg-form">
            <p>
              <strong className="seg-ok">Ativada.</strong> Ao entrar, o sistema pede o código do
              aplicativo no celular.
            </p>
            <p>
              Códigos de recuperação restantes:{' '}
              <strong data-testid="codigos-restantes">{restantes ?? '…'}</strong>
              {restantes === 0 && (
                <span className="seg-aviso">
                  {' '}
                  — gere novos códigos para não ficar sem saída se perder o celular.
                </span>
              )}
            </p>
            {erroMfa && (
              <div role="alert" className="seg-erro">
                {erroMfa}
              </div>
            )}
            <div className="seg-linha">
              <button
                type="button"
                className="seg-sec"
                onClick={() => void gerarCodigos()}
                disabled={ocupadoMfa}
              >
                Gerar novos códigos de recuperação
              </button>
              {podeDesativar ? (
                <button type="button" className="seg-sec" onClick={() => setModoMfa('desativar')}>
                  Desativar
                </button>
              ) : (
                <small>A sua organização exige a verificação para administradores.</small>
              )}
            </div>
          </div>
        ) : (
          <div className="seg-form">
            <p>
              Pede um código do celular além da senha. É opcional e protege a sua conta se alguém
              descobrir a senha.
            </p>
            <button type="button" className="primary-btn" onClick={() => setModoMfa('ativar')}>
              Ativar verificação em duas etapas
            </button>
          </div>
        )}
      </section>

      {/* Organizações */}
      {orgs.length > 1 && (
        <section className="seg-bloco">
          <h4>
            <Building2 size={16} /> Minhas organizações
          </h4>
          <ul className="seg-lista">
            {orgs.map((o) => (
              <li key={o.tenant_id}>
                <span>
                  <strong>{o.nome}</strong>
                  {o.atual && <em> · aberta agora</em>}
                </span>
                {!o.atual && (
                  <button
                    type="button"
                    className="seg-sec"
                    onClick={() => void abrirOrganizacao(o)}
                  >
                    Abrir
                  </button>
                )}
              </li>
            ))}
          </ul>
        </section>
      )}

      {/* Sessões */}
      <section className="seg-bloco">
        <h4>
          <Monitor size={16} /> Onde você está conectado
        </h4>
        <p className="seg-sub">Último acesso: {dataHora(ultimoAcesso)}</p>
        <ul className="seg-lista">
          {sessoes.map((s) => (
            <li key={s.id}>
              <span>
                <strong>{nomeDoDispositivo(s.user_agent)}</strong>
                {s.atual && <em> · este aparelho</em>}
                <small>
                  {' '}
                  IP {s.ip ?? '—'} · último uso {dataHora(s.ultimo_uso)}
                </small>
              </span>
            </li>
          ))}
          {sessoes.length === 0 && <li>Nenhuma sessão registrada.</li>}
        </ul>
        {sessoes.length > 1 && (
          <button type="button" className="seg-sec" onClick={() => void encerrarOutras()}>
            Encerrar as outras sessões
          </button>
        )}
      </section>

      {/* Últimas ações */}
      <section className="seg-bloco">
        <h4>Suas últimas ações</h4>
        <ul className="seg-lista">
          {acoes.map((a) => (
            <li key={a.id}>
              <span>
                {a.description || a.action || 'Ação registrada'}
                <small> · {dataHora(a.created_at)}</small>
              </span>
            </li>
          ))}
          {acoes.length === 0 && <li>Nenhuma ação registrada ainda.</li>}
        </ul>
      </section>

      <MeusDadosLgpd />

      <style>{`
        .seg-perfil { display: grid; gap: 20px; }
        .seg-bloco { border: 1px solid #f1f5f9; border-radius: 20px; padding: 22px; }
        [data-theme='dark'] .seg-bloco { border-color: #334155; }
        .seg-bloco h4 { display: flex; gap: 8px; align-items: center; margin: 0 0 14px; font-size: 15px; font-weight: 800; }
        .seg-form { display: grid; gap: 10px; max-width: 420px; }
        .seg-form p { margin: 0; font-size: 14px; line-height: 1.5; }
        .seg-form input { padding: 12px 14px; border-radius: 12px; border: 2px solid #e2e8f0; background: transparent; color: inherit; font-size: 14px; }
        [data-theme='dark'] .seg-form input { border-color: #334155; }
        .seg-form small, .seg-sub { color: #64748b; font-size: 12px; margin: 0; }
        .seg-erro { color: #dc2626; font-size: 13px; font-weight: 600; }
        .seg-ok { color: #16a34a; }
        .seg-aviso { color: #b45309; }
        .seg-linha { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; }
        .seg-sec { padding: 10px 14px; border-radius: 12px; border: 1px solid rgba(127,127,127,.4); background: transparent; color: inherit; font-weight: 700; font-size: 13px; cursor: pointer; }
        .seg-lista { list-style: none; margin: 0 0 12px; padding: 0; display: grid; gap: 8px; font-size: 14px; }
        .seg-lista li { display: flex; justify-content: space-between; gap: 12px; align-items: center; }
        .seg-lista small { color: #64748b; }
        .seg-lista em { color: #16a34a; font-style: normal; font-weight: 700; }
      `}</style>
    </div>
  );
};
