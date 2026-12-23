import React from 'react';
import { Link } from 'react-router-dom';
import { useSystemSettings } from '../../../contexts/SystemSettingsContext';
import { useTemaPublico } from '../hooks/useTemaPublico';
import { partirTitulo } from '../titulo';
import { TauzeLogo } from './HeroSection';
import { Icone } from './icones';
import '../LandingVisual.css';
import './TelaPublica.css';

export interface IndicadorExemplo {
  label: string;
  value: string;
  change: string;
  positive: boolean;
}

interface TelaPublicaProps {
  sobretitulo: string;
  titulo: string;
  apoio: React.ReactNode;
  indicadores: IndicadorExemplo[];
  /** Botão principal da barra. */
  botaoBarra: { rotulo: string; para: string };
  children: React.ReactNode;
}

/** Rótulo salvo todo em maiúsculas no admin é exibido em caixa de frase, como na página inicial. */
const emFrase = (rotulo: string): string => {
  if (rotulo !== rotulo.toLocaleUpperCase('pt-BR')) {
    return rotulo;
  }
  const baixo = rotulo.toLocaleLowerCase('pt-BR').replace(/\bgmd\b/g, 'GMD');
  return baixo.charAt(0).toLocaleUpperCase('pt-BR') + baixo.slice(1);
};

/** Moldura de login e cadastro: mesma barra, fontes, cores e tema da página inicial. */
export const TelaPublica: React.FC<TelaPublicaProps> = ({
  sobretitulo,
  titulo,
  apoio,
  indicadores,
  botaoBarra,
  children,
}) => {
  const { settings } = useSystemSettings();
  const [tema, setTema] = useTemaPublico();
  const [inicio, destaque] = partirTitulo(titulo);

  return (
    <div data-theme={tema} className="lpv2 tp">
      <div className="v2-nav-fixa">
        <nav className="v2-nav" aria-label="Principal">
          <Link to="/" className="v2-marca">
            {settings.logo_base64 ? (
              <img src={settings.logo_base64} alt="" width={26} height={26} />
            ) : (
              <TauzeLogo size={26} />
            )}
            <strong>{settings.system_name || 'Tauze ERP'}</strong>
          </Link>
          <div className="v2-nav-acoes">
            <button
              type="button"
              className="v2-icone-botao"
              onClick={() => setTema(tema === 'dark' ? 'light' : 'dark')}
              title="Alternar tema"
              aria-label={tema === 'dark' ? 'Mudar para o tema claro' : 'Mudar para o tema escuro'}
            >
              <Icone nome={tema === 'dark' ? 'sol' : 'lua'} tamanho={19} />
            </button>
            <Link to={botaoBarra.para} className="btn-primary v2-nav-cta">
              {botaoBarra.rotulo}
            </Link>
          </div>
        </nav>
      </div>

      <main className="tp-grade">
        <section className="tp-apresentacao" aria-label="Sobre o sistema">
          <p className="v2-sobretitulo">{sobretitulo}</p>
          <h2 className="tp-titulo">
            {inicio} <span className="v2-grifo">{destaque}</span>
          </h2>
          <p className="v2-hero-sub">{apoio}</p>
          {indicadores.length > 0 && (
            <div className="v2-painel tp-painel">
              <div className="v2p-barra-topo">
                <strong>Centro de Comando</strong>
                <span className="v2p-selo">Dados de exemplo</span>
              </div>
              <div className="tp-indicadores">
                {indicadores.map((k) => (
                  <div key={k.label} className="v2p-bloco">
                    <div className="v2p-rotulo">{emFrase(k.label)}</div>
                    <div className="v2p-valor">{k.value}</div>
                    <div className={`v2p-nota${k.positive ? '' : ' alerta'}`}>{k.change}</div>
                  </div>
                ))}
              </div>
            </div>
          )}
          <p className="v2-garantias">Pesagem e manejo sem sinal · Conciliação OFX</p>
        </section>

        <section className="tp-cartao">{children}</section>
      </main>
    </div>
  );
};
