import React, { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import {
  POLITICA_SENHA_PADRAO,
  descreverPolitica,
  normalizarPolitica,
  validarSenha,
  type PoliticaSenha,
} from '../../utils/senha';
import { CampoSenha, Recado, TelaAcesso } from './TelaAcesso';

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

  return (
    <TelaAcesso titulo="Definir a senha">
      {pronto === null && <p className="ini-acesso-apoio">Conferindo o link</p>}
      {pronto === false && (
        <>
          <p className="ini-acesso-apoio">
            Este link venceu ou já foi usado. Se você recebeu um convite, peça outro ao
            administrador. Se esqueceu a senha, peça um link novo na tela de entrada.
          </p>
          <p className="ini-acesso-fim">
            <Link to="/login">Ir para a tela de entrada</Link>
          </p>
        </>
      )}
      {pronto === true && !ok && (
        <form onSubmit={salvar}>
          <CampoSenha
            id="nova-senha"
            rotulo="Nova senha"
            autoComplete="new-password"
            value={senha}
            onChange={(e) => setSenha(e.target.value)}
            ajuda={`Regra: ${descreverPolitica(politica)}.`}
          />
          <CampoSenha
            id="repete-senha"
            rotulo="Repita a senha"
            autoComplete="new-password"
            value={confirma}
            onChange={(e) => setConfirma(e.target.value)}
          />
          {erro && <Recado tipo="erro">{erro}</Recado>}
          <button type="submit" className="ini-botao" disabled={salvando}>
            {salvando ? 'Salvando' : 'Salvar e entrar'}
          </button>
        </form>
      )}
      {ok && (
        <p className="ini-acesso-apoio" role="status">
          Senha salva. Entrando no sistema.
        </p>
      )}
    </TelaAcesso>
  );
};
