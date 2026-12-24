import React, { useState } from 'react';
import { useSystemSettings } from '../../../../contexts/SystemSettingsContext';
import { BarraSalvar, Bloco, CampoSite, gravarConfiguracao } from './SiteForm';

export const LoginSettingsPage: React.FC = () => {
  const { settings, refreshSettings } = useSystemSettings();
  const [titulo, setTitulo] = useState(settings.login_hero_title);
  const [apoio, setApoio] = useState(settings.login_hero_subtitle);
  const [salvando, setSalvando] = useState(false);

  const [anterior, setAnterior] = useState(settings);
  if (anterior !== settings) {
    setAnterior(settings);
    setTitulo(settings.login_hero_title);
    setApoio(settings.login_hero_subtitle);
  }

  const salvar = async () => {
    setSalvando(true);
    if (await gravarConfiguracao({ login_hero_title: titulo, login_hero_subtitle: apoio })) {
      await refreshSettings();
    }
    setSalvando(false);
  };

  return (
    <div className="saas-view-wrapper management-content" style={{ width: '100%', maxWidth: 820 }}>
      <Bloco titulo="Textos da tela de login">
        <CampoSite
          id="login-titulo"
          rotulo="Título"
          valor={titulo}
          mudar={setTitulo}
          exemplo="Entrar no Tauze"
          ajuda="Fica acima do formulário. Em branco, vale o texto de exemplo."
        />
        <CampoSite
          id="login-apoio"
          rotulo="Texto de apoio"
          valor={apoio}
          mudar={setApoio}
          linhas={2}
          ajuda="Aparece logo abaixo do título. Em branco, não aparece."
        />
      </Bloco>
      <BarraSalvar
        mudou={titulo !== settings.login_hero_title || apoio !== settings.login_hero_subtitle}
        salvando={salvando}
        salvar={() => void salvar()}
      />
    </div>
  );
};
