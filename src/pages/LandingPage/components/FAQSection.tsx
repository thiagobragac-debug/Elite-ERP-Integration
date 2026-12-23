import React from 'react';
import { Link } from 'react-router-dom';
import { TauzeLogo } from './HeroSection';
import { useSystemSettings } from '../../../contexts/SystemSettingsContext';
import { LeadFormSection } from './LeadFormSection';
import { CTA_TESTE } from '../cta';

interface FAQSectionProps {
  faqOpen: number | null;
  setFaqOpen: (index: number | null) => void;
  mostrarFaq?: boolean;
}

export const FAQSection: React.FC<FAQSectionProps> = ({
  faqOpen,
  setFaqOpen,
  mostrarFaq = true,
}) => {
  const { settings } = useSystemSettings();

  const defaultFaqs = [
    {
      q: 'O sistema funciona sem internet no campo?',
      a: 'Nas tarefas de campo, sim: pesagem em lote, manejo sanitário, trato, abastecimento, eventos reprodutivos, remanejamento e o checklist diário da frota. Com sinal, toque em "Preparar para o campo" no menu: o sistema guarda no aparelho os animais, lotes, produtos, máquinas e saldos da fazenda. Sem sinal, você abre a tela, lança, e os registros ficam guardados e são enviados sozinhos quando a conexão volta, sem duplicar. As demais telas (financeiro, relatórios, cadastros) precisam de internet.',
    },
    {
      q: 'Quais balanças e bastões funcionam?',
      a: 'Balanças Tru-Test, Gallagher, Coimma e Digistar com Bluetooth BLE conectam direto em celular ou tablet Android e em computador, sempre pelo Chrome ou Edge. Por cabo USB, só no computador. No iPhone e no iPad o navegador não permite a conexão: a pesagem é digitada na mesma tela. Bastões que funcionam como teclado preenchem o brinco eletrônico em qualquer aparelho. Antes de comprar equipamento, fale com nossa equipe para confirmar o modelo.',
    },
    {
      q: 'Como funciona a conciliação bancária?',
      a: 'Você importa o extrato do seu banco (arquivo OFX) e o sistema sugere o casamento com as contas a pagar e a receber, sem digitação.',
    },
    {
      q: 'É possível gerenciar múltiplas fazendas?',
      a: 'Sim. O painel central consolida todas as unidades num único dashboard executivo. Você pode filtrar por fazenda ou ver o agregado do grupo.',
    },
    {
      q: 'Quanto tempo leva a implantação?',
      a: 'Depende do tamanho da operação. Você pode começar sozinho no teste de 14 dias, importando o rebanho por planilha, e falar com nossa equipe para combinar a implantação.',
    },
    {
      q: 'O sistema controla notas fiscais?',
      a: 'O sistema registra as notas de entrada e de saída, gera o estoque, as contas a pagar e a receber e a numeração dos documentos de venda. A transmissão à SEFAZ ainda é feita no seu emissor fiscal.',
    },
    {
      q: 'Quanto custa e como funciona o teste grátis?',
      a: 'Você testa 14 dias com todos os módulos, sem cartão de crédito. Depois escolhe o plano que cabe na sua operação (veja a seção Planos). Não há fidelidade.',
    },
    {
      q: 'E se eu quiser cancelar?',
      a: 'Sem fidelidade: você cancela a assinatura quando quiser, pelo próprio sistema, na área de Administração. O acesso segue até o fim do período já pago.',
    },
    {
      q: 'Meus dados estão seguros?',
      a: 'Os dados de cada organização ficam isolados no servidor, e cada usuário só vê o que o perfil dele permite. O bloqueio após tentativas de login erradas e a verificação em duas etapas podem ser ligados pelo administrador.',
    },
    {
      q: 'Posso importar minha planilha de rebanho?',
      a: 'Sim. O cadastro de animais aceita importação por planilha, e você pode começar por ela no período de teste.',
    },
    {
      q: 'Quantos usuários posso ter?',
      a: 'O limite de usuários depende do plano contratado, e cada pessoa recebe um perfil com acesso só às telas de que precisa (por exemplo, vaqueiro, capataz, veterinário ou financeiro).',
    },
    {
      q: 'O sistema cuida da GTA e do romaneio de embarque?',
      a: 'O romaneio de embarque registra os animais, a placa e o número da GTA, e bloqueia o embarque de animal em carência. A emissão da GTA em si continua no órgão de defesa agropecuária do seu estado.',
    },
    {
      q: 'Qual a diferença para controlar em planilha?',
      a: 'Os módulos conversam entre si: uma compra de animais alimenta o rebanho e o financeiro, a pesagem atualiza o ganho de peso do lote, e a venda gera a conta a receber. Você lança uma vez, sem redigitar em outra planilha.',
    },
  ];

  const numeroWhatsapp = String(settings.landing_whatsapp || '').replace(/\D/g, '');
  const faqs =
    settings.landing_faq_items && settings.landing_faq_items.length > 0
      ? settings.landing_faq_items
      : defaultFaqs;

  const testimonials =
    settings.landing_testimonials && settings.landing_testimonials.length > 0
      ? settings.landing_testimonials
      : [];

  const faqSchema = {
    '@context': 'https://schema.org',
    '@type': 'FAQPage',
    mainEntity: faqs.map((faq) => ({
      '@type': 'Question',
      name: faq.q,
      acceptedAnswer: {
        '@type': 'Answer',
        text: faq.a,
      },
    })),
  };

  return (
    <>
      {mostrarFaq && <script type="application/ld+json">{JSON.stringify(faqSchema)}</script>}
      {/* ──── TESTIMONIALS ──── */}
      {testimonials.length > 0 && (
        <section style={{ padding: '100px 40px' }}>
          <div style={{ maxWidth: 1280, margin: '0 auto' }}>
            <div style={{ textAlign: 'center', marginBottom: 60 }}>
              <div
                style={{
                  fontSize: 11,
                  fontWeight: 800,
                  color: 'rgb(var(--landing-brand))',
                  letterSpacing: '0.1em',
                  marginBottom: 14,
                }}
              >
                DEPOIMENTOS
              </div>
              <h2
                style={{
                  fontSize: 'clamp(26px, 3.5vw, 42px)',
                  fontWeight: 900,
                  letterSpacing: '-0.03em',
                }}
              >
                O que dizem os produtores
              </h2>
            </div>

            <div
              style={{
                display: 'grid',
                gridTemplateColumns: 'repeat(auto-fit, minmax(280px, 1fr))',
                gap: 20,
              }}
            >
              {testimonials.map((t, i) => (
                <div key={i} className="glass-card" style={{ padding: 28 }}>
                  <div
                    style={{
                      fontSize: 32,
                      color: 'rgba(var(--landing-brand),0.3)',
                      fontWeight: 900,
                      marginBottom: 16,
                      lineHeight: 1,
                    }}
                  >
                    "
                  </div>
                  <p
                    style={{
                      fontSize: 14,
                      color: 'var(--landing-glass-60)',
                      lineHeight: 1.8,
                      marginBottom: 24,
                    }}
                  >
                    {t.text}
                  </p>
                  <div style={{ borderTop: '1px solid var(--landing-glass-06)', paddingTop: 18 }}>
                    <div
                      style={{
                        fontSize: 14,
                        fontWeight: 800,
                        color: 'rgb(var(--landing-text-main))',
                      }}
                    >
                      {t.name}
                    </div>
                    <div style={{ fontSize: 11, color: 'var(--landing-glass-60)', marginTop: 3 }}>
                      {t.role}
                    </div>
                  </div>
                </div>
              ))}
            </div>
          </div>
        </section>
      )}

      {/* ──── FAQ ──── (o formulário de contato e o CTA final abaixo aparecem sempre: LAN-02) */}
      {mostrarFaq && (
        <section
          id="faq"
          style={{
            padding: '100px 40px',
            background: 'var(--landing-glass-015)',
            borderTop: '1px solid var(--landing-glass-05)',
          }}
        >
          <div style={{ maxWidth: 760, margin: '0 auto' }}>
            <div style={{ textAlign: 'center', marginBottom: 60 }}>
              <div
                style={{
                  fontSize: 11,
                  fontWeight: 800,
                  color: 'rgb(var(--landing-brand))',
                  letterSpacing: '0.1em',
                  marginBottom: 14,
                }}
              >
                PERGUNTAS FREQUENTES
              </div>
              <h2
                style={{
                  fontSize: 'clamp(26px, 3.5vw, 42px)',
                  fontWeight: 900,
                  letterSpacing: '-0.03em',
                }}
              >
                Dúvidas comuns
              </h2>
            </div>

            <div>
              {faqs.map((f, i) => (
                <div key={i} className="faq-item">
                  <button
                    className="faq-btn"
                    id={`faq-q-${i}`}
                    aria-expanded={faqOpen === i}
                    aria-controls={`faq-a-${i}`}
                    onClick={() => setFaqOpen(faqOpen === i ? null : i)}
                  >
                    <span>{f.q}</span>
                    <span
                      style={{
                        fontSize: 20,
                        color: 'var(--landing-glass-60)',
                        flexShrink: 0,
                        transform: faqOpen === i ? 'rotate(45deg)' : 'none',
                        transition: 'transform 0.3s',
                      }}
                    >
                      +
                    </span>
                  </button>
                  {faqOpen === i && (
                    <div
                      className="faq-answer"
                      id={`faq-a-${i}`}
                      role="region"
                      aria-labelledby={`faq-q-${i}`}
                    >
                      {f.a}
                    </div>
                  )}
                </div>
              ))}
            </div>
          </div>
        </section>
      )}

      <LeadFormSection />

      {/* ──── CTA ──── */}
      <section
        id="contato"
        style={{ padding: '100px 40px', position: 'relative', overflow: 'hidden' }}
      >
        <div style={{ position: 'absolute', inset: 0, pointerEvents: 'none' }}>
          <div
            style={{
              position: 'absolute',
              top: '-30%',
              left: '50%',
              transform: 'translateX(-50%)',
              width: 800,
              height: 800,
              background:
                'radial-gradient(circle, rgba(var(--landing-brand),0.1) 0%, transparent 65%)',
              animation: 'glow-pulse 5s ease-in-out infinite',
            }}
          />
        </div>

        <div style={{ maxWidth: 680, margin: '0 auto', textAlign: 'center', position: 'relative' }}>
          <div
            style={{
              width: 72,
              height: 72,
              borderRadius: 22,
              background: 'rgba(var(--landing-brand),0.12)',
              border: '1px solid rgba(var(--landing-brand),0.25)',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              margin: '0 auto 28px',
            }}
          >
            <TauzeLogo size={38} />
          </div>

          <h2
            style={{
              fontSize: 'clamp(30px, 5vw, 52px)',
              fontWeight: 900,
              letterSpacing: '-0.03em',
              marginBottom: 18,
              lineHeight: 1.1,
            }}
          >
            Pronto para transformar
            <br />a gestão da sua fazenda?
          </h2>
          <p
            style={{
              fontSize: 16,
              color: 'var(--landing-glass-60)',
              lineHeight: 1.7,
              marginBottom: 40,
              maxWidth: 500,
              margin: '0 auto 40px',
            }}
          >
            Teste o sistema por 14 dias com todos os módulos, sem cartão de crédito.
          </p>

          <div style={{ display: 'flex', gap: 14, justifyContent: 'center', flexWrap: 'wrap' }}>
            <Link
              to="/cadastro"
              className="btn-primary"
              style={{ fontSize: 16, padding: '17px 36px' }}
            >
              {CTA_TESTE}
            </Link>
            {numeroWhatsapp && (
              <a
                href={`https://wa.me/${numeroWhatsapp}?text=Olá!%20Tenho%20interesse%20em%20conhecer%20o%20${encodeURIComponent(settings.system_name || 'Tauze ERP')}.`}
                target="_blank"
                rel="noopener noreferrer"
                className="btn-ghost"
                style={{ fontSize: 16, padding: '17px 36px' }}
              >
                <span>Falar no WhatsApp</span>
              </a>
            )}
          </div>

          <div
            style={{
              marginTop: 32,
              display: 'flex',
              gap: 28,
              justifyContent: 'center',
              flexWrap: 'wrap',
            }}
          >
            {['Sem cartão de crédito', 'Sem fidelidade'].map((t) => (
              <span
                key={t}
                style={{
                  fontSize: 12,
                  color: 'var(--landing-glass-60)',
                  fontWeight: 600,
                  display: 'flex',
                  alignItems: 'center',
                  gap: 6,
                }}
              >
                <span aria-hidden="true" style={{ color: 'rgb(var(--landing-brand))' }}>
                  ✓
                </span>{' '}
                {t}
              </span>
            ))}
          </div>
        </div>
      </section>
    </>
  );
};
