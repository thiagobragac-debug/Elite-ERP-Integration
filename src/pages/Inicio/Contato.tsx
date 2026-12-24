import React, { useState } from 'react';
import { SISTEMAS_PRODUCAO } from '../../components/Onboarding/sistemasProducao';
import { trackLanding } from '../../lib/landingTrack';
import { PRIVACY_CONTACT_EMAIL, TERMS_VERSION } from '../../lib/legal';
import { useNoNavegador } from '../../lib/visitante';
import { UFS, mascararTelefone, telefoneValido } from '../../utils/contato';
import { enviarContato } from './dados';

const CHAVE_ESPERA = '@tauze_lead_enviado_em';
const ESPERA_MS = 60_000;

const VAZIO = {
  nome: '',
  email: '',
  telefone: '',
  fazenda: '',
  cabecas: '',
  sistema: '',
  municipio: '',
  uf: '',
  recado: '',
  aceite: false,
  site: '', // campo invisível: robô preenche, pessoa não
};
type Campos = typeof VAZIO;

const lerUltimoEnvio = () => {
  try {
    return Number(localStorage.getItem(CHAVE_ESPERA) || 0);
  } catch {
    return 0;
  }
};

export const montarContato = (c: Campos) => ({
  name: c.nome.trim(),
  email: c.email.trim(),
  phone: c.telefone,
  company_name: c.fazenda.trim() || null,
  notes:
    [
      c.cabecas ? `Rebanho: ${c.cabecas} cabeças` : '',
      c.sistema ? `Sistema de produção: ${c.sistema}` : '',
      c.municipio.trim() || c.uf
        ? `Local: ${[c.municipio.trim(), c.uf].filter(Boolean).join('/')}`
        : '',
      c.recado.trim(),
    ]
      .filter(Boolean)
      .join('\n') || null,
  status: 'Pendente',
});

export const Contato: React.FC<{ whatsapp: string; email: string }> = ({ whatsapp, email }) => {
  const [c, setC] = useState<Campos>(VAZIO);
  const [erro, setErro] = useState<{ campo?: keyof Campos; texto: string; falha?: boolean } | null>(
    null
  );
  const [enviando, setEnviando] = useState(false);
  const [enviado, setEnviado] = useState(false);
  // antes de o código chegar, um envio nativo poria os dados da pessoa no endereço da página
  const pronto = useNoNavegador(() => true, false);

  const mudar =
    (campo: keyof Campos) =>
    (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>) => {
      const v =
        campo === 'aceite'
          ? (e.target as HTMLInputElement).checked
          : campo === 'telefone'
            ? mascararTelefone(e.target.value)
            : campo === 'cabecas'
              ? e.target.value.replace(/\D/g, '').slice(0, 7)
              : e.target.value;
      setC((a) => ({ ...a, [campo]: v }));
      if (erro?.campo === campo) {
        setErro(null);
      }
    };

  const recusar = (campo: keyof Campos, texto: string) => {
    setErro({ campo, texto });
    document.getElementById(`contato-${campo}`)?.focus();
  };

  const enviar = async (e: React.FormEvent) => {
    e.preventDefault();
    if (enviando) {
      return;
    }
    if (c.site) {
      setEnviado(true); // robô: finge sucesso e não grava
      return;
    }
    if (!c.nome.trim()) {
      return recusar('nome', 'Diga o seu nome.');
    }
    if (!/^\S+@\S+\.\S+$/.test(c.email.trim())) {
      return recusar('email', 'Confira o e-mail: falta o @ ou o final.');
    }
    if (!telefoneValido(c.telefone)) {
      return recusar('telefone', 'Informe um telefone com DDD.');
    }
    if (!c.aceite) {
      return recusar('aceite', 'Marque esta caixa para podermos responder.');
    }
    if (Date.now() - lerUltimoEnvio() < ESPERA_MS) {
      setErro({ texto: 'Recebemos seu contato agora há pouco. Aguarde um minuto para outro.' });
      return;
    }
    setErro(null);
    setEnviando(true);
    const r = await enviarContato(montarContato(c), TERMS_VERSION);
    setEnviando(false);
    if (!r.ok) {
      setErro({
        texto: r.recusa ?? 'Não foi possível enviar agora. O que você escreveu continua aqui.',
        falha: !r.recusa,
      });
      return;
    }
    try {
      localStorage.setItem(CHAVE_ESPERA, String(Date.now()));
    } catch {
      // armazenamento bloqueado: só perde a espera entre envios
    }
    trackLanding('lead_enviado', { com_rebanho: !!c.cabecas });
    setC(VAZIO);
    setEnviado(true);
  };

  if (enviado) {
    return (
      <div className="ini-form ini-form-ok" role="status">
        <h3>Recebemos o seu contato</h3>
        <p>Vamos responder pelo telefone ou pelo e-mail que você informou.</p>
        <button
          type="button"
          className="ini-botao ini-botao-linha"
          onClick={() => setEnviado(false)}
        >
          Enviar outro contato
        </button>
      </div>
    );
  }

  const ligar = (campo: keyof Campos) => ({
    id: `contato-${campo}`,
    name: campo,
    'aria-invalid': erro?.campo === campo || undefined,
    'aria-describedby': erro?.campo === campo ? 'contato-erro' : undefined,
    onChange: mudar(campo),
  });
  const aviso = (campo?: keyof Campos) =>
    erro &&
    erro.campo === campo && (
      <p id="contato-erro" className="ini-erro" role="alert">
        {erro.texto}{' '}
        {erro.falha &&
          (whatsapp ? (
            <a href={`https://wa.me/${whatsapp}`} target="_blank" rel="noopener noreferrer">
              Falar pelo WhatsApp
            </a>
          ) : (
            <a href={`mailto:${email}`}>Escrever para {email}</a>
          ))}
      </p>
    );

  return (
    <form className="ini-form" onSubmit={enviar} noValidate aria-label="Formulário de contato">
      <div className="ini-campo">
        <label htmlFor="contato-nome">Seu nome</label>
        <input {...ligar('nome')} value={c.nome} autoComplete="name" required />
        {aviso('nome')}
      </div>
      <div className="ini-campo">
        <label htmlFor="contato-telefone">Telefone ou WhatsApp, com DDD</label>
        <input
          {...ligar('telefone')}
          value={c.telefone}
          type="tel"
          inputMode="tel"
          autoComplete="tel-national"
          required
        />
        {aviso('telefone')}
      </div>
      <div className="ini-campo">
        <label htmlFor="contato-email">E-mail</label>
        <input
          {...ligar('email')}
          value={c.email}
          type="email"
          inputMode="email"
          autoComplete="email"
          required
        />
        {aviso('email')}
      </div>
      <div className="ini-campo">
        <label htmlFor="contato-fazenda">
          Fazenda <span>(opcional)</span>
        </label>
        <input {...ligar('fazenda')} value={c.fazenda} autoComplete="organization" />
      </div>
      <div className="ini-campo">
        <label htmlFor="contato-cabecas">
          Quantas cabeças <span>(opcional)</span>
        </label>
        <input {...ligar('cabecas')} value={c.cabecas} inputMode="numeric" />
      </div>
      <div className="ini-campo">
        <label htmlFor="contato-sistema">
          Sistema de produção <span>(opcional)</span>
        </label>
        <select {...ligar('sistema')} value={c.sistema}>
          <option value="">Escolha</option>
          {SISTEMAS_PRODUCAO.map((s) => (
            <option key={s.id} value={s.rotulo}>
              {s.rotulo}
            </option>
          ))}
        </select>
      </div>
      <div className="ini-campo">
        <label htmlFor="contato-municipio">
          Município <span>(opcional)</span>
        </label>
        <input {...ligar('municipio')} value={c.municipio} autoComplete="address-level2" />
      </div>
      <div className="ini-campo">
        <label htmlFor="contato-uf">
          Estado <span>(opcional)</span>
        </label>
        <select {...ligar('uf')} value={c.uf} autoComplete="address-level1">
          <option value="">Escolha</option>
          {UFS.map((u) => (
            <option key={u}>{u}</option>
          ))}
        </select>
      </div>
      <div className="ini-campo ini-campo-largo">
        <label htmlFor="contato-recado">
          O que você quer resolver primeiro <span>(opcional)</span>
        </label>
        <textarea {...ligar('recado')} value={c.recado} rows={3} maxLength={1000} />
      </div>
      <div className="ini-armadilha" aria-hidden="true">
        <label htmlFor="contato-site">Não preencha</label>
        <input {...ligar('site')} value={c.site} tabIndex={-1} autoComplete="off" />
      </div>
      <div className="ini-campo-largo">
        <label className="ini-aceite" htmlFor="contato-aceite">
          <input {...ligar('aceite')} type="checkbox" checked={c.aceite} />
          <span>
            Aceito que o Tauze use estes dados para responder ao meu contato, conforme a{' '}
            <a href="/privacidade">Política de Privacidade</a>. Para retirar o aceite, escreva para{' '}
            {PRIVACY_CONTACT_EMAIL}.
          </span>
        </label>
        {aviso('aceite')}
      </div>
      <div className="ini-campo-largo ini-form-fim">
        <button type="submit" className="ini-botao" disabled={!pronto || enviando}>
          {enviando ? 'Enviando' : 'Enviar contato'}
        </button>
        {aviso()}
      </div>
    </form>
  );
};
