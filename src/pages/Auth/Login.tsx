import React, { useState } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../../contexts/AuthContext';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
import { supabase } from '../../lib/supabase';
import { mensagemAmigavel } from '../../utils/erros';
import { Tela } from '../Inicio/partes';
import { BotaoGoogle, Campo, CampoSenha, Recado, TelaAcesso } from './TelaAcesso';

export const Login: React.FC = () => {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [isLoading, setIsLoading] = useState(false);
  const [isGoogleLoading, setIsGoogleLoading] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(() =>
    new URLSearchParams(window.location.search).get('entrada') === 'recusada'
      ? 'O acesso não foi concluído ou o link venceu. Tente entrar de novo.'
      : null
  );
  const [aviso, setAviso] = useState<string | null>(null);
  const { login, loginWithGoogle } = useAuth();
  const { settings } = useSystemSettings();

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setIsLoading(true);
    setErrorMessage(null);
    setAviso(null);
    try {
      const { error } = await login(email, password);
      if (error) {
        setErrorMessage(
          /invalid login credentials/i.test(error.message)
            ? 'E-mail ou senha incorretos.'
            : mensagemAmigavel(error, 'Falha no login. Verifique suas credenciais.')
        );
      }
    } catch {
      setErrorMessage('Erro inesperado ao acessar o sistema.');
    } finally {
      setIsLoading(false);
    }
  };

  const handleEsqueciSenha = async () => {
    setErrorMessage(null);
    setAviso(null);
    if (!email.trim()) {
      setErrorMessage('Digite o seu e-mail e toque de novo em "Esqueci a senha".');
      document.getElementById('login-email')?.focus();
      return;
    }
    const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), {
      redirectTo: `${window.location.origin}/definir-senha`,
    });
    if (error) {
      setErrorMessage('Não foi possível enviar o e-mail agora. Tente de novo em instantes.');
    } else {
      setAviso('Se o e-mail estiver cadastrado, enviamos um link para definir uma nova senha.');
    }
  };

  const handleGoogleLogin = async () => {
    setIsGoogleLoading(true);
    setErrorMessage(null);
    setAviso(null);
    try {
      const { error } = await loginWithGoogle();
      if (error) {
        setErrorMessage('Falha ao conectar com Google. Tente novamente.');
        setIsGoogleLoading(false);
      }
      // Se ok, o navegador sai desta página: o botão segue ocupado até lá
    } catch {
      setErrorMessage('Erro inesperado ao conectar com Google.');
      setIsGoogleLoading(false);
    }
  };

  return (
    <TelaAcesso
      titulo={settings.login_hero_title || 'Entrar no Tauze'}
      apoio={settings.login_hero_subtitle}
      topo={{ rotulo: 'Teste grátis', para: '/cadastro' }}
      lado={
        <Tela
          arquivo="animal"
          largura={1500}
          altura={931}
          alt="Ficha do animal 2147 no Tauze: 492 kg, ganho de 1,324 kg por dia, previsão de abate e curva de peso desde a desmama."
          legenda="Ficha do animal 2147, da fazenda de exemplo."
        />
      }
    >
      <form onSubmit={handleSubmit}>
        <Campo
          id="login-email"
          rotulo="E-mail"
          type="email"
          inputMode="email"
          value={email}
          onChange={(e) => setEmail(e.target.value)}
          required
          autoComplete="email"
        />
        <CampoSenha
          id="login-password"
          rotulo="Senha"
          value={password}
          onChange={(e) => setPassword(e.target.value)}
          required
          autoComplete="current-password"
          aoLado={
            <button
              type="button"
              className="ini-como-link"
              onClick={() => void handleEsqueciSenha()}
            >
              Esqueci a senha
            </button>
          }
        />
        {errorMessage && <Recado tipo="erro">{errorMessage}</Recado>}
        {aviso && <Recado tipo="certo">{aviso}</Recado>}
        <button type="submit" className="ini-botao" disabled={isLoading}>
          {isLoading ? 'Entrando' : 'Entrar'}
        </button>
      </form>
      <BotaoGoogle
        rotulo="Continuar com Google"
        ocupado={isGoogleLoading}
        desligado={isLoading}
        aoClicar={() => void handleGoogleLogin()}
      />
      <p className="ini-acesso-fim">
        Ainda não tem conta? <Link to="/cadastro">Criar conta</Link>
      </p>
    </TelaAcesso>
  );
};
