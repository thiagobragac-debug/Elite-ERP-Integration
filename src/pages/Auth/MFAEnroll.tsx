import React, { useEffect, useState } from 'react';
import { Loader2, LogOut, ShieldCheck, Smartphone } from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useAuth } from '../../contexts/AuthContext';
import { useExigenciaMfa } from '../../hooks/useExigenciaMfa';
import { AtivarMfa } from '../../components/Seguranca/AtivarMfa';

// Tela de verificação em duas etapas. Três situações:
//  - a conta já tem aplicativo cadastrado e falta confirmar o código ("desafio");
//  - perdeu o celular: usa um código de recuperação ("recuperar") — nunca fica sem saída;
//  - precisa cadastrar o aplicativo (dono do SaaS ou organização que exige MFA) ("cadastro").
// Em todas há o botão "Sair".

type Modo = 'carregando' | 'desafio' | 'recuperar' | 'cadastro';

const MENSAGEM_RECUPERACAO: Record<string, string> = {
  invalido: 'Código de recuperação não confere. Confira se digitou os 10 caracteres.',
  bloqueado:
    'Muitas tentativas erradas. Tente de novo em 15 minutos ou peça a outro administrador da sua conta para redefinir a verificação.',
  sem_mfa: 'Esta conta já está sem a verificação em duas etapas.',
};

export const MFAEnroll: React.FC = () => {
  const { setAal, logout } = useAuth();
  const navigate = useNavigate();
  const { decisao, recarregar, organizacaoExige, papel } = useExigenciaMfa();
  const [modo, setModo] = useState<Modo>('carregando');
  const [fatorId, setFatorId] = useState('');
  const [codigo, setCodigo] = useState('');
  const [codigoRecup, setCodigoRecup] = useState('');
  const [erro, setErro] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);

  const definirModo = async () => {
    try {
      const { data } = await supabase.auth.mfa.listFactors();
      const verificado = data?.totp?.find((f) => f.status === 'verified');
      if (verificado) {
        const { data: aalData } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
        if (aalData?.currentLevel === 'aal2') {
          navigate('/', { replace: true });
          return;
        }
        setFatorId(verificado.id);
        setModo('desafio');
        return;
      }
    } catch (e: any) {
      setErro(e?.message || 'Não foi possível consultar a sua conta.');
    }
    setModo('cadastro');
  };

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- consulta inicial dos fatores
    void definirModo();
    // eslint-disable-next-line react-hooks/exhaustive-deps -- roda uma vez
  }, []);

  // Sem fator e sem exigência (ex.: depois de usar um código de recuperação): nada a fazer aqui.
  useEffect(() => {
    if (modo === 'cadastro' && decisao === 'liberar') {
      navigate('/', { replace: true });
    }
  }, [modo, decisao, navigate]);

  const confirmarCodigo = async () => {
    if (codigo.length !== 6) {
      return;
    }
    setOcupado(true);
    setErro(null);
    try {
      const { data: desafio, error: e1 } = await supabase.auth.mfa.challenge({ factorId: fatorId });
      if (e1) {
        throw e1;
      }
      const { error: e2 } = await supabase.auth.mfa.verify({
        factorId: fatorId,
        challengeId: desafio.id,
        code: codigo,
      });
      if (e2) {
        throw e2;
      }
      setAal('aal2');
      navigate('/', { replace: true });
    } catch (e: any) {
      setErro(
        /invalid|expired/i.test(e?.message ?? '')
          ? 'Código incorreto ou vencido. Use o código mais recente do aplicativo.'
          : e?.message || 'Não foi possível confirmar o código.'
      );
    } finally {
      setOcupado(false);
    }
  };

  const usarRecuperacao = async () => {
    setOcupado(true);
    setErro(null);
    try {
      const { data, error } = await supabase.rpc('mfa_usar_codigo_recuperacao', {
        p_codigo: codigoRecup,
      });
      if (error) {
        throw error;
      }
      const r = data as { ok: boolean; motivo?: string };
      if (!r?.ok) {
        setErro(MENSAGEM_RECUPERACAO[r?.motivo ?? ''] ?? 'Não foi possível usar o código.');
        return;
      }
      // O aplicativo foi desvinculado: atualiza a sessão para a conta reconhecer isso.
      await supabase.auth.refreshSession();
      toast.success(
        'Acesso recuperado. A verificação em duas etapas foi desligada — ative de novo em Meu Perfil › Segurança.'
      );
      setCodigoRecup('');
      await recarregar();
      await definirModo();
    } catch (e: any) {
      setErro(e?.message || 'Não foi possível usar o código.');
    } finally {
      setOcupado(false);
    }
  };

  const sair = async () => {
    await logout();
    navigate('/login', { replace: true });
  };

  const obrigatorio = papel === 'SAAS_ADMIN' || organizacaoExige;

  return (
    <div className="mfa-pagina">
      <div className="mfa-cartao">
        <div className="mfa-icone">
          <ShieldCheck size={30} />
        </div>

        {modo === 'carregando' && (
          <div style={{ display: 'flex', gap: 8, justifyContent: 'center', alignItems: 'center' }}>
            <Loader2 size={18} className="animate-spin" /> Carregando…
          </div>
        )}

        {modo === 'desafio' && (
          <>
            <h1>Confirme que é você</h1>
            <p>
              Digite o código de 6 números que aparece no aplicativo autenticador do seu celular.
            </p>
            <input
              className="mfa-codigo"
              inputMode="numeric"
              autoComplete="one-time-code"
              maxLength={6}
              placeholder="000000"
              aria-label="Código de 6 dígitos"
              value={codigo}
              onChange={(e) => setCodigo(e.target.value.replace(/\D/g, ''))}
              onKeyDown={(e) => e.key === 'Enter' && void confirmarCodigo()}
              autoFocus
            />
            {erro && (
              <div role="alert" className="mfa-erro">
                {erro}
              </div>
            )}
            <button
              className="mfa-primario"
              onClick={() => void confirmarCodigo()}
              disabled={ocupado || codigo.length !== 6}
            >
              {ocupado ? 'Confirmando…' : 'Entrar'}
            </button>
            <button
              className="mfa-link"
              onClick={() => {
                setErro(null);
                setModo('recuperar');
              }}
            >
              Perdi o celular ou não tenho o aplicativo
            </button>
          </>
        )}

        {modo === 'recuperar' && (
          <>
            <h1>Usar um código de recuperação</h1>
            <p>
              Digite um dos códigos que você guardou ao ativar a verificação (formato XXXXX-XXXXX).
              Ele desliga a verificação em duas etapas desta conta; depois você pode cadastrar o
              aplicativo de novo.
            </p>
            <input
              className="mfa-codigo mfa-codigo-texto"
              placeholder="XXXXX-XXXXX"
              aria-label="Código de recuperação"
              value={codigoRecup}
              onChange={(e) => setCodigoRecup(e.target.value.toUpperCase())}
              onKeyDown={(e) => e.key === 'Enter' && void usarRecuperacao()}
              maxLength={11}
              autoFocus
            />
            {erro && (
              <div role="alert" className="mfa-erro">
                {erro}
              </div>
            )}
            <button
              className="mfa-primario"
              onClick={() => void usarRecuperacao()}
              disabled={ocupado || codigoRecup.replace(/[^A-Za-z0-9]/g, '').length < 10}
            >
              {ocupado ? 'Verificando…' : 'Usar código'}
            </button>
            <p className="mfa-dica">
              Sem os códigos? Peça a outro administrador da sua conta para redefinir a sua
              verificação em Administração › Usuários.
            </p>
            <button
              className="mfa-link"
              onClick={() => {
                setErro(null);
                setModo('desafio');
              }}
            >
              Voltar
            </button>
          </>
        )}

        {modo === 'cadastro' && (
          <>
            <h1>Proteja o seu acesso</h1>
            <p>
              {obrigatorio
                ? 'Sua organização exige verificação em duas etapas para administradores. Leva um minuto.'
                : 'A verificação em duas etapas pede um código do celular além da senha. É opcional.'}
            </p>
            <div className="mfa-dica-linha">
              <Smartphone size={16} /> Funciona com Google Authenticator, Microsoft Authenticator ou
              Authy.
            </div>
            <div className="mfa-form">
              <AtivarMfa
                onConcluido={() => {
                  void recarregar();
                  navigate('/', { replace: true });
                }}
                onCancelar={obrigatorio ? undefined : () => navigate('/', { replace: true })}
              />
            </div>
          </>
        )}

        <button className="mfa-sair" onClick={() => void sair()}>
          <LogOut size={14} /> Sair
        </button>
      </div>

      <style>{`
        .mfa-pagina { min-height: 100vh; display: flex; align-items: center; justify-content: center;
          background: #0f172a; color: #f8fafc; padding: 24px; font-family: 'Inter', sans-serif; }
        .mfa-cartao { width: 100%; max-width: 440px; background: rgba(30,41,59,.85); border: 1px solid rgba(255,255,255,.1);
          border-radius: 24px; padding: 36px 32px; text-align: center; box-shadow: 0 25px 50px -12px rgba(0,0,0,.5); }
        .mfa-icone { width: 64px; height: 64px; margin: 0 auto 20px; border-radius: 20px; display: flex;
          align-items: center; justify-content: center; background: rgba(16,185,129,.12); color: #10b981; }
        .mfa-cartao h1 { font-size: 1.5rem; font-weight: 800; margin: 0 0 10px; }
        .mfa-cartao p { color: #94a3b8; line-height: 1.55; margin: 0 0 20px; font-size: 14px; }
        .mfa-form { text-align: left; }
        .mfa-cartao .mfa-codigo { width: 100%; box-sizing: border-box; padding: 16px; border-radius: 14px; border: 2px solid rgba(255,255,255,.12);
          background: rgba(0,0,0,.25); color: #fff; font-size: 2rem; font-weight: 800; text-align: center; letter-spacing: .4em; margin-bottom: 16px; }
        .mfa-cartao .mfa-codigo::placeholder { color: #64748b; opacity: 1; }
        .mfa-cartao .mfa-codigo-texto { font-size: 1.4rem; letter-spacing: .15em; }
        /* a regra geral pinta de branco o campo selecionado ou sob o mouse: aqui a letra é branca */
        .mfa-cartao .mfa-codigo:hover, .mfa-cartao .mfa-codigo:focus { background: rgba(0,0,0,.25); }
        .mfa-cartao .mfa-codigo:focus { outline: none; border-color: #10b981; }
        .mfa-primario { width: 100%; padding: 14px; border: none; border-radius: 14px; background: #10b981; color: #fff;
          font-size: 1rem; font-weight: 800; cursor: pointer; }
        .mfa-primario:disabled { opacity: .5; cursor: not-allowed; }
        .mfa-link { background: none; border: none; color: #94a3b8; margin-top: 14px; cursor: pointer; text-decoration: underline; font-size: 13px; }
        .mfa-erro { background: rgba(239,68,68,.12); color: #fca5a5; padding: 10px 12px; border-radius: 10px; font-size: 13px; margin-bottom: 14px; }
        .mfa-dica { font-size: 12px; margin-top: 16px; margin-bottom: 0; }
        .mfa-dica-linha { display: flex; gap: 8px; align-items: center; justify-content: center; color: #cbd5e1; font-size: 13px; margin-bottom: 18px; }
        .mfa-sair { display: flex; gap: 6px; align-items: center; margin: 22px auto 0; background: none; border: none;
          color: #64748b; cursor: pointer; font-size: 13px; }
        .mfa-sair:hover { color: #f8fafc; }
      `}</style>
    </div>
  );
};
