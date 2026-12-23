import React, { useState } from 'react';
import { motion } from 'framer-motion';
import { supabase } from '../../../lib/supabase';
import toast from 'react-hot-toast';
import { Link } from 'react-router-dom';
import { trackLanding } from '../../../lib/landingTrack';
import { useSystemSettings } from '../../../contexts/SystemSettingsContext';
import { UFS, mascararTelefone, soDigitos, telefoneValido } from '../../../utils/contato';
import { SISTEMAS_PRODUCAO } from '../../../components/Onboarding/sistemasProducao';
import { PRIVACY_CONTACT_EMAIL, TERMS_VERSION } from '../../../lib/legal';

const COOLDOWN_KEY = '@tauze_lead_enviado_em';
const COOLDOWN_MS = 60_000;

export const LeadFormSection: React.FC = () => {
  const { settings } = useSystemSettings();
  const whatsapp = soDigitos(settings.landing_whatsapp);
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [phone, setPhone] = useState('');
  const [companyName, setCompanyName] = useState('');
  const [notes, setNotes] = useState('');
  const [cabecas, setCabecas] = useState('');
  const [uf, setUf] = useState('');
  const [municipio, setMunicipio] = useState('');
  const [sistema, setSistema] = useState('');
  const [aceite, setAceite] = useState(false);
  const [armadilha, setArmadilha] = useState(''); // campo invisível: robô preenche, pessoa não
  const [loading, setLoading] = useState(false);
  const [success, setSuccess] = useState(false);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (armadilha) {
      // robô: finge sucesso e não grava
      setSuccess(true);
      return;
    }
    if (!name || !email) {
      toast.error('Por favor, preencha pelo menos Nome e E-mail.');
      return;
    }
    if (!telefoneValido(phone)) {
      toast.error('Informe um celular com DDD para podermos retornar.');
      return;
    }
    if (!aceite) {
      toast.error('Para enviar, aceite o uso dos seus dados para contato.');
      return;
    }
    const ultimo = Number(localStorage.getItem(COOLDOWN_KEY) || 0);
    if (Date.now() - ultimo < COOLDOWN_MS) {
      toast.error('Recebemos seu contato agora há pouco. Aguarde um minuto para enviar outro.');
      return;
    }

    try {
      setLoading(true);
      const lead = {
        name,
        email,
        phone,
        company_name: companyName || null,
        notes:
          [
            cabecas ? `Rebanho: ${cabecas} cabeças` : '',
            sistema ? `Sistema de produção: ${sistema}` : '',
            municipio.trim() || uf
              ? `Local: ${[municipio.trim(), uf].filter(Boolean).join('/')}`
              : '',
            notes,
          ]
            .filter(Boolean)
            .join('\n') || null,
        status: 'Pendente',
      };
      let { error } = await supabase
        .from('saas_leads')
        .insert([{ ...lead, consent_version: TERMS_VERSION } as typeof lead]);
      // banco ainda sem a coluna de consentimento (migration não aplicada): grava sem ela
      if (error?.code === 'PGRST204') {
        ({ error } = await supabase.from('saas_leads').insert([lead]));
      }

      if (error) {
        throw error;
      }

      localStorage.setItem(COOLDOWN_KEY, String(Date.now()));
      trackLanding('lead_enviado', { com_rebanho: !!cabecas });
      toast.success('Contato enviado com sucesso! Retornaremos em breve.');
      setSuccess(true);
      setAceite(false);
      setCabecas('');
      setUf('');
      setMunicipio('');
      setSistema('');
      setName('');
      setEmail('');
      setPhone('');
      setCompanyName('');
      setNotes('');
    } catch (err: any) {
      console.error('Erro ao enviar lead:', err);
      toast.error(
        // P0001 = recusa da proteção do banco (limite de envios ou dado inválido)
        err?.code === 'P0001'
          ? err.message
          : 'Não foi possível enviar agora. Tente novamente em instantes ou fale pelo WhatsApp.'
      );
    } finally {
      setLoading(false);
    }
  };

  return (
    <section
      id="lead-contact-form"
      style={{
        padding: '80px 40px',
        background: 'var(--landing-glass-005)',
        borderTop: '1px solid var(--landing-glass-05)',
        position: 'relative',
      }}
    >
      <div style={{ maxWidth: 680, margin: '0 auto' }}>
        <div style={{ textAlign: 'center', marginBottom: 40 }}>
          <div
            style={{
              fontSize: 11,
              fontWeight: 800,
              color: 'rgb(var(--landing-brand))',
              letterSpacing: '0.1em',
              marginBottom: 14,
            }}
          >
            FALE CONOSCO
          </div>
          <h2
            style={{
              fontSize: 'clamp(24px, 3vw, 36px)',
              fontWeight: 900,
              letterSpacing: '-0.02em',
              color: 'rgb(var(--landing-text-main))',
              marginBottom: 12,
            }}
          >
            Fale com um especialista
          </h2>
          <p style={{ fontSize: 14, color: 'var(--landing-glass-60)', lineHeight: 1.6 }}>
            Para operações maiores, redes de fazendas ou dúvidas sobre planos e implantação:
            preencha os campos abaixo e nossa equipe entrará em contato.
          </p>
        </div>

        {success ? (
          <motion.div
            initial={{ opacity: 0, scale: 0.95 }}
            animate={{ opacity: 1, scale: 1 }}
            style={{
              background: 'rgba(var(--landing-brand), 0.08)',
              border: '1px solid rgba(var(--landing-brand), 0.2)',
              borderRadius: '20px',
              padding: '40px',
              textAlign: 'center',
            }}
          >
            <div
              style={{
                width: '60px',
                height: '60px',
                borderRadius: '50%',
                background: 'rgba(var(--landing-brand), 0.15)',
                color: 'rgb(var(--landing-brand))',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                fontSize: '28px',
                margin: '0 auto 20px',
              }}
            >
              ✓
            </div>
            <h3
              style={{
                fontSize: '20px',
                fontWeight: 800,
                color: 'rgb(var(--landing-text-main))',
                marginBottom: 10,
              }}
            >
              Mensagem Recebida!
            </h3>
            <p
              style={{
                fontSize: 14,
                color: 'var(--landing-glass-70)',
                lineHeight: 1.6,
                marginBottom: 20,
              }}
            >
              Agradecemos seu contato. Nossa equipe vai analisar suas informações e entrar em
              contato por telefone ou e-mail.
            </p>
            {whatsapp && (
              <a
                href={`https://wa.me/${whatsapp}?text=${encodeURIComponent('Olá, acabei de enviar um pedido de contato pelo site do Tauze.')}`}
                target="_blank"
                rel="noopener noreferrer"
                className="btn-primary"
                style={{ fontSize: '13px', padding: '10px 24px', marginRight: 12 }}
              >
                Falar agora no WhatsApp
              </a>
            )}
            <button
              onClick={() => setSuccess(false)}
              className="btn-ghost"
              style={{ fontSize: '13px', padding: '10px 24px' }}
            >
              Enviar outra mensagem
            </button>
          </motion.div>
        ) : (
          <motion.form
            onSubmit={handleSubmit}
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            className="glass-card"
            style={{
              padding: '36px',
              display: 'flex',
              flexDirection: 'column',
              gap: '20px',
              background: 'var(--landing-glass-03)',
              backdropFilter: 'blur(20px)',
              border: '1px solid var(--landing-glass-05)',
              borderRadius: '24px',
            }}
          >
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '20px' }}>
              <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
                <label
                  htmlFor="lead-nome"
                  style={{ fontSize: '12px', fontWeight: 700, color: 'var(--landing-glass-70)' }}
                >
                  Nome Completo <span style={{ color: '#ef4444' }}>*</span>
                </label>
                <input
                  id="lead-nome"
                  maxLength={120}
                  type="text"
                  required
                  placeholder="Seu nome"
                  value={name}
                  onChange={(e) => setName(e.target.value)}
                  style={{
                    background: 'var(--landing-glass-03)',
                    border: '1px solid var(--landing-glass-10)',
                    borderRadius: '12px',
                    padding: '12px 16px',
                    color: 'rgb(var(--landing-text-main))',
                    fontSize: '14px',
                    outline: 'none',
                    transition: 'border-color 0.2s',
                  }}
                  onFocus={(e) => (e.target.style.borderColor = 'hsl(var(--brand))')}
                  onBlur={(e) => (e.target.style.borderColor = 'var(--landing-glass-10)')}
                />
              </div>

              <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
                <label
                  htmlFor="lead-email"
                  style={{ fontSize: '12px', fontWeight: 700, color: 'var(--landing-glass-70)' }}
                >
                  E-mail <span style={{ color: '#ef4444' }}>*</span>
                </label>
                <input
                  id="lead-email"
                  maxLength={160}
                  type="email"
                  required
                  placeholder="seu@email.com"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  style={{
                    background: 'var(--landing-glass-03)',
                    border: '1px solid var(--landing-glass-10)',
                    borderRadius: '12px',
                    padding: '12px 16px',
                    color: 'rgb(var(--landing-text-main))',
                    fontSize: '14px',
                    outline: 'none',
                    transition: 'border-color 0.2s',
                  }}
                  onFocus={(e) => (e.target.style.borderColor = 'hsl(var(--brand))')}
                  onBlur={(e) => (e.target.style.borderColor = 'var(--landing-glass-10)')}
                />
              </div>
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '20px' }}>
              <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
                <label
                  htmlFor="lead-phone"
                  style={{ fontSize: '12px', fontWeight: 700, color: 'var(--landing-glass-70)' }}
                >
                  Celular / WhatsApp <span style={{ color: '#ef4444' }}>*</span>
                </label>
                <input
                  id="lead-phone"
                  type="tel"
                  required
                  inputMode="tel"
                  autoComplete="tel"
                  placeholder="(00) 00000-0000"
                  value={phone}
                  onChange={(e) => setPhone(mascararTelefone(e.target.value))}
                  style={{
                    background: 'var(--landing-glass-03)',
                    border: '1px solid var(--landing-glass-10)',
                    borderRadius: '12px',
                    padding: '12px 16px',
                    color: 'rgb(var(--landing-text-main))',
                    fontSize: '14px',
                    outline: 'none',
                    transition: 'border-color 0.2s',
                  }}
                  onFocus={(e) => (e.target.style.borderColor = 'hsl(var(--brand))')}
                  onBlur={(e) => (e.target.style.borderColor = 'var(--landing-glass-10)')}
                />
              </div>

              <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
                <label
                  htmlFor="lead-fazenda"
                  style={{ fontSize: '12px', fontWeight: 700, color: 'var(--landing-glass-70)' }}
                >
                  Nome da Fazenda ou Empresa
                </label>
                <input
                  id="lead-fazenda"
                  maxLength={160}
                  type="text"
                  placeholder="Ex: Fazenda Santa Maria"
                  value={companyName}
                  onChange={(e) => setCompanyName(e.target.value)}
                  style={{
                    background: 'var(--landing-glass-03)',
                    border: '1px solid var(--landing-glass-10)',
                    borderRadius: '12px',
                    padding: '12px 16px',
                    color: 'rgb(var(--landing-text-main))',
                    fontSize: '14px',
                    outline: 'none',
                    transition: 'border-color 0.2s',
                  }}
                  onFocus={(e) => (e.target.style.borderColor = 'hsl(var(--brand))')}
                  onBlur={(e) => (e.target.style.borderColor = 'var(--landing-glass-10)')}
                />
              </div>
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '20px' }}>
              <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
                <label
                  htmlFor="lead-municipio"
                  style={{ fontSize: '12px', fontWeight: 700, color: 'var(--landing-glass-70)' }}
                >
                  Município
                </label>
                <input
                  id="lead-municipio"
                  type="text"
                  maxLength={60}
                  placeholder="Ex: Uberaba"
                  value={municipio}
                  onChange={(e) => setMunicipio(e.target.value)}
                  style={{
                    background: 'var(--landing-glass-03)',
                    border: '1px solid var(--landing-glass-10)',
                    borderRadius: '12px',
                    padding: '12px 16px',
                    color: 'rgb(var(--landing-text-main))',
                    fontSize: '14px',
                    outline: 'none',
                  }}
                />
              </div>
              <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
                <label
                  htmlFor="lead-uf"
                  style={{ fontSize: '12px', fontWeight: 700, color: 'var(--landing-glass-70)' }}
                >
                  Estado
                </label>
                <select
                  id="lead-uf"
                  value={uf}
                  onChange={(e) => setUf(e.target.value)}
                  style={{
                    background: 'var(--landing-glass-03)',
                    border: '1px solid var(--landing-glass-10)',
                    borderRadius: '12px',
                    padding: '12px 16px',
                    color: 'rgb(var(--landing-text-main))',
                    fontSize: '14px',
                    outline: 'none',
                  }}
                >
                  <option value="">Selecione</option>
                  {UFS.map((u) => (
                    <option key={u} value={u}>
                      {u}
                    </option>
                  ))}
                </select>
              </div>
            </div>

            <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
              <label
                htmlFor="lead-sistema"
                style={{ fontSize: '12px', fontWeight: 700, color: 'var(--landing-glass-70)' }}
              >
                Sistema de produção
              </label>
              <select
                id="lead-sistema"
                value={sistema}
                onChange={(e) => setSistema(e.target.value)}
                style={{
                  background: 'var(--landing-glass-03)',
                  border: '1px solid var(--landing-glass-10)',
                  borderRadius: '12px',
                  padding: '12px 16px',
                  color: 'rgb(var(--landing-text-main))',
                  fontSize: '14px',
                  outline: 'none',
                }}
              >
                <option value="">Selecione</option>
                {SISTEMAS_PRODUCAO.map((s) => (
                  <option key={s.id} value={s.rotulo}>
                    {s.rotulo}
                  </option>
                ))}
              </select>
            </div>

            <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
              <label
                htmlFor="lead-mensagem"
                style={{ fontSize: '12px', fontWeight: 700, color: 'var(--landing-glass-70)' }}
              >
                Como podemos ajudar? (Mensagem)
              </label>
              <textarea
                id="lead-mensagem"
                maxLength={1800}
                rows={3}
                placeholder="Conte-nos brevemente o tamanho da sua propriedade ou os desafios principais atuais..."
                value={notes}
                onChange={(e) => setNotes(e.target.value)}
                style={{
                  background: 'var(--landing-glass-03)',
                  border: '1px solid var(--landing-glass-10)',
                  borderRadius: '12px',
                  padding: '12px 16px',
                  color: 'rgb(var(--landing-text-main))',
                  fontSize: '14px',
                  outline: 'none',
                  resize: 'vertical',
                  transition: 'border-color 0.2s',
                }}
                onFocus={(e) => (e.target.style.borderColor = 'hsl(var(--brand))')}
                onBlur={(e) => (e.target.style.borderColor = 'var(--landing-glass-10)')}
              />
            </div>

            <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
              <label
                htmlFor="lead-cabecas"
                style={{ fontSize: '12px', fontWeight: 700, color: 'var(--landing-glass-70)' }}
              >
                Quantas cabeças você tem? (opcional)
              </label>
              <input
                id="lead-cabecas"
                type="text"
                inputMode="numeric"
                placeholder="Ex: 800"
                value={cabecas}
                onChange={(e) => setCabecas(e.target.value.replace(/\D/g, '').slice(0, 7))}
                style={{
                  background: 'var(--landing-glass-03)',
                  border: '1px solid var(--landing-glass-10)',
                  borderRadius: '12px',
                  padding: '12px 16px',
                  color: 'rgb(var(--landing-text-main))',
                  fontSize: '14px',
                  outline: 'none',
                }}
              />
            </div>

            <input
              type="text"
              name="website"
              tabIndex={-1}
              autoComplete="off"
              aria-hidden="true"
              value={armadilha}
              onChange={(e) => setArmadilha(e.target.value)}
              style={{ position: 'absolute', left: '-9999px', width: 1, height: 1, opacity: 0 }}
            />

            <label
              htmlFor="lead-aceite"
              style={{
                display: 'flex',
                gap: 10,
                alignItems: 'flex-start',
                fontSize: 12,
                color: 'var(--landing-glass-60)',
                lineHeight: 1.5,
                cursor: 'pointer',
              }}
            >
              <input
                id="lead-aceite"
                type="checkbox"
                checked={aceite}
                onChange={(e) => setAceite(e.target.checked)}
                style={{
                  marginTop: 2,
                  width: 16,
                  height: 16,
                  minHeight: 0,
                  padding: 0,
                  flexShrink: 0,
                  accentColor: '#008f4e',
                }}
              />
              <span>
                Concordo em receber contato da equipe sobre o sistema e com o tratamento dos meus
                dados conforme a{' '}
                <Link
                  to="/privacidade"
                  target="_blank"
                  style={{ color: 'rgb(var(--landing-brand))' }}
                >
                  Política de Privacidade
                </Link>
                .
              </span>
            </label>
            <p
              style={{ fontSize: 11, color: 'var(--landing-glass-60)', lineHeight: 1.5, margin: 0 }}
            >
              Usamos nome, contato e mensagem apenas para responder a este pedido e apresentar o
              sistema. Não vendemos nem repassamos para publicidade. Você pode pedir acesso,
              correção ou exclusão a qualquer momento
              {PRIVACY_CONTACT_EMAIL ? ` pelo e-mail ${PRIVACY_CONTACT_EMAIL}` : ''}.
            </p>

            <button
              type="submit"
              disabled={loading}
              className="btn-primary"
              style={{
                width: '100%',
                justifyContent: 'center',
                padding: '14px',
                borderRadius: '12px',
                fontSize: '14px',
                fontWeight: 800,
                marginTop: '10px',
                cursor: loading ? 'not-allowed' : 'pointer',
              }}
            >
              {loading ? 'ENVIANDO INFORMAÇÕES...' : 'FALAR COM ESPECIALISTA'}
            </button>
          </motion.form>
        )}
      </div>
    </section>
  );
};
