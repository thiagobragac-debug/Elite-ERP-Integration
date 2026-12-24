import React, { useState } from 'react';
import { TEMA_LANDING_KEY, temaInicial } from '../../lib/temaLanding';
import { Marca } from '../Inicio/partes';
import '../Inicio/Inicio.css';
import './TelaAcesso.css';

interface TelaAcessoProps {
  titulo: string;
  apoio?: React.ReactNode;
  /** Link do topo: leva à outra tela (login ou cadastro). */
  topo?: { rotulo: string; para: string };
  /** O que fica ao lado do formulário. No celular, `lado` vem depois dele. */
  lado?: React.ReactNode;
  children: React.ReactNode;
}

/** Moldura de login, cadastro e definição de senha: topo, cores, letras e tema da página inicial. */
export const TelaAcesso: React.FC<TelaAcessoProps> = ({ titulo, apoio, topo, lado, children }) => {
  const [tema, setTema] = useState(temaInicial);
  const trocarTema = () => {
    const novo = tema === 'dark' ? 'light' : 'dark';
    setTema(novo);
    try {
      localStorage.setItem(TEMA_LANDING_KEY, novo);
    } catch {
      // armazenamento bloqueado: vale só para esta visita
    }
  };

  return (
    <div className="ini ini-acesso" data-tema={tema}>
      <header className="ini-topo">
        <div className="ini-largura">
          <a href="/" className="ini-marca" title="Voltar para a página inicial">
            <Marca />
            <span>Tauze</span>
          </a>
          <div className="ini-acoes">
            <button
              type="button"
              className="ini-tema"
              onClick={trocarTema}
              aria-label="Trocar entre tema claro e escuro"
              title="Trocar entre tema claro e escuro"
            >
              <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true">
                <circle cx="12" cy="12" r="8" fill="none" stroke="currentColor" strokeWidth="1.8" />
                <path d="M12 4a8 8 0 0 1 0 16Z" fill="currentColor" />
              </svg>
            </button>
            {topo && (
              <a href={topo.para} className="ini-botao ini-botao-linha ini-botao-topo">
                {topo.rotulo}
              </a>
            )}
          </div>
        </div>
      </header>
      <main className={`ini-largura ini-acesso-grade${lado ? '' : ' ini-acesso-so'}`}>
        <div className="ini-acesso-form">
          <h1>{titulo}</h1>
          {apoio && <p className="ini-acesso-apoio">{apoio}</p>}
          {children}
        </div>
        {lado && <aside className="ini-acesso-lado">{lado}</aside>}
      </main>
    </div>
  );
};

type CampoProps = React.InputHTMLAttributes<HTMLInputElement> & { id: string; rotulo: string };

export const Campo: React.FC<CampoProps> = ({ rotulo, className = '', ...resto }) => (
  <div className={`ini-campo ${className}`}>
    <label htmlFor={resto.id}>{rotulo}</label>
    <input {...resto} />
  </div>
);

/** Senha com botão de mostrar. `ajuda` fica ligada ao campo para o leitor de tela. */
export const CampoSenha: React.FC<CampoProps & { ajuda?: string; aoLado?: React.ReactNode }> = ({
  rotulo,
  ajuda,
  aoLado,
  ...resto
}) => {
  const [visivel, setVisivel] = useState(false);
  return (
    <div className="ini-campo">
      <div className="ini-senha-rotulo">
        <label htmlFor={resto.id}>{rotulo}</label>
        {aoLado}
      </div>
      <div className="ini-senha">
        <input
          {...resto}
          type={visivel ? 'text' : 'password'}
          aria-describedby={ajuda ? `${resto.id}-ajuda` : undefined}
        />
        <button
          type="button"
          aria-label={visivel ? 'Esconder a senha' : 'Mostrar a senha'}
          onClick={() => setVisivel((v) => !v)}
        >
          {visivel ? 'Esconder' : 'Mostrar'}
        </button>
      </div>
      {ajuda && (
        <p id={`${resto.id}-ajuda`} className="ini-ajuda">
          {ajuda}
        </p>
      )}
    </div>
  );
};

/** Erro interrompe o leitor de tela; confirmação espera a vez. */
export const Recado: React.FC<{ tipo: 'erro' | 'certo'; children: React.ReactNode }> = ({
  tipo,
  children,
}) => (
  <p className={`ini-recado ini-recado-${tipo}`} role={tipo === 'erro' ? 'alert' : 'status'}>
    {children}
  </p>
);

export const BotaoGoogle: React.FC<{
  rotulo: string;
  ocupado: boolean;
  desligado: boolean;
  aoClicar: () => void;
}> = ({ rotulo, ocupado, desligado, aoClicar }) => (
  <>
    <p className="ini-ou">ou</p>
    <button
      type="button"
      className="ini-botao ini-botao-linha ini-google"
      onClick={aoClicar}
      disabled={ocupado || desligado}
    >
      <svg width="20" height="20" viewBox="0 0 48 48" aria-hidden="true">
        <path
          fill="#EA4335"
          d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"
        />
        <path
          fill="#4285F4"
          d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"
        />
        <path
          fill="#FBBC05"
          d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"
        />
        <path
          fill="#34A853"
          d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"
        />
      </svg>
      {ocupado ? 'Abrindo o Google' : rotulo}
    </button>
  </>
);
