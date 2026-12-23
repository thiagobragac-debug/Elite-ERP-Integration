import React, { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import {
  POLITICA_SENHA_PADRAO,
  descreverPolitica,
  normalizarPolitica,
  validarSenha,
  type PoliticaSenha,
} from '../../utils/senha';

// Destino do link do e-mail de convite e de "esqueci minha senha". O Supabase abre uma sessão
// temporária a partir do link; aqui a pessoa escolhe a própria senha (nunca passa por nós).
export const DefinirSenha: React.FC = () => {
  const navigate = useNavigate();
  const [pronto, setPronto] = useState<boolean | null>(null);
  const [senha, setSenha] = useState('');
  const [confirma, setConfirma] = useState('');
  const [erro, setErro] = useState<string | null>(null);
  const [salvando, setSalvando] = useState(false);
  const [ok, setOk] = useState(false);
  const [politica, setPolitica] = useState<PoliticaSenha>(POLITICA_SENHA_PADRAO);

  useEffect(() => {
    let vivo = true;
    void supabase.auth.getSession().then(({ data }) => {
      if (vivo && data.session) {
        setPronto(true);
      }
    });
    const { data: sub } = supabase.auth.onAuthStateChange((_e, session) => {
      if (session) {
        setPronto(true);
      }
    });
    // O link pode demorar a virar sessão; se não vier, avisa que o link venceu.
    const t = setTimeout(() => vivo && setPronto((p) => p === true), 4000);
    return () => {
      vivo = false;
      clearTimeout(t);
      sub.subscription.unsubscribe();
    };
  }, []);

  // Quem chega pelo convite já tem organização: vale a política da aba Segurança dela.
  useEffect(() => {
    if (pronto !== true) {
      return;
    }
    void supabase.rpc('politica_senha_do_meu_tenant').then(({ data }) => {
      if (data) {
        setPolitica(normalizarPolitica(data));
      }
    });
  }, [pronto]);

  const salvar = async (e: React.FormEvent) => {
    e.preventDefault();
    setErro(null);
    const problemas = validarSenha(senha, politica);
    if (problemas.length > 0) {
      setErro(problemas.join(' '));
      return;
    }
    if (senha !== confirma) {
      setErro('As senhas não conferem.');
      return;
    }
    setSalvando(true);
    const { error } = await supabase.auth.updateUser({ password: senha });
    setSalvando(false);
    if (error) {
      setErro(error.message || 'Não foi possível salvar a senha.');
      return;
    }
    setOk(true);
    setTimeout(() => navigate('/', { replace: true }), 1200);
  };

  const campo: React.CSSProperties = {
    width: '100%',
    padding: '12px 14px',
    borderRadius: 10,
    border: '1px solid #cbd5e1',
    fontSize: 14,
    boxSizing: 'border-box',
  };

  return (
    <div
      className="definir-senha"
      style={{
        minHeight: '100vh',
        display: 'grid',
        placeItems: 'center',
        background: '#f1f5f9',
        padding: 16,
      }}
    >
      {/* o cartão é sempre claro: sem isto o tema escuro do app pinta os campos de cinza */}
      <style>{`.definir-senha input { background: #fff !important; color: #0f172a !important; }
.definir-senha input::placeholder { color: #64748b !important; }`}</style>
      <form
        onSubmit={salvar}
        style={{
          width: '100%',
          maxWidth: 380,
          background: '#fff',
          borderRadius: 16,
          padding: 28,
          boxShadow: '0 10px 30px rgba(15,23,42,.08)',
          display: 'grid',
          gap: 14,
        }}
      >
        <h1 style={{ margin: 0, fontSize: 20, color: '#0f172a' }}>Definir sua senha</h1>
        {pronto === null && <p style={{ margin: 0, color: '#64748b' }}>Validando o link…</p>}
        {pronto === false && (
          <p style={{ margin: 0, color: '#b91c1c', fontSize: 14 }}>
            Este link venceu ou já foi usado. Peça um novo convite ao administrador ou use “Esqueci
            minha senha” na tela de login.
          </p>
        )}
        {pronto === true && !ok && (
          <>
            <input
              type="password"
              autoComplete="new-password"
              placeholder="Nova senha"
              value={senha}
              onChange={(e) => setSenha(e.target.value)}
              style={campo}
              aria-label="Nova senha"
            />
            <div style={{ color: '#64748b', fontSize: 12 }}>
              A senha precisa ter {descreverPolitica(politica)}.
            </div>
            <input
              type="password"
              autoComplete="new-password"
              placeholder="Repita a senha"
              value={confirma}
              onChange={(e) => setConfirma(e.target.value)}
              style={campo}
              aria-label="Repita a senha"
            />
            {erro && <div style={{ color: '#b91c1c', fontSize: 13, fontWeight: 600 }}>{erro}</div>}
            <button
              type="submit"
              disabled={salvando}
              style={{
                padding: '12px 14px',
                borderRadius: 10,
                border: 'none',
                background: '#00b865',
                color: '#fff',
                fontWeight: 700,
                cursor: salvando ? 'wait' : 'pointer',
              }}
            >
              {salvando ? 'Salvando…' : 'Salvar senha e entrar'}
            </button>
          </>
        )}
        {ok && (
          <p style={{ margin: 0, color: '#15803d', fontWeight: 600 }}>Senha salva. Entrando…</p>
        )}
      </form>
    </div>
  );
};
