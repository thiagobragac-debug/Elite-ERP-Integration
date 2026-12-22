import React from 'react';

export const WorkflowSection: React.FC = () => {
  return (
    <>
      {/* ──── WORKFLOW SECTION ──── */}
      <section style={{ padding: '100px 40px' }}>
        <div style={{ maxWidth: 1000, margin: '0 auto' }}>
          <div style={{ textAlign: 'center', marginBottom: 64 }}>
            <div
              style={{
                fontSize: 11,
                fontWeight: 800,
                color: 'rgb(var(--landing-brand))',
                letterSpacing: '0.1em',
                marginBottom: 14,
              }}
            >
              FLUXO INTEGRADO
            </div>
            <h2
              style={{
                fontSize: 'clamp(28px, 4vw, 44px)',
                fontWeight: 900,
                letterSpacing: '-0.03em',
                marginBottom: 16,
              }}
            >
              Do campo ao balanço em um único fluxo
            </h2>
            <p
              style={{
                fontSize: 16,
                color: 'var(--landing-glass-60)',
                maxWidth: 500,
                margin: '0 auto',
              }}
            >
              Cada operação física alimenta automaticamente o financeiro. Sem redigitação.
            </p>
          </div>

          <div style={{ position: 'relative' }}>
            {/* connector line */}
            <div
              style={{
                position: 'absolute',
                top: 28,
                left: 28,
                right: 28,
                height: 2,
                background:
                  'linear-gradient(90deg, rgb(var(--landing-brand)), #3b82f6, #8b5cf6, #f59e0b)',
                borderRadius: 2,
                opacity: 0.3,
              }}
            />

            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 16 }}>
              {[
                {
                  step: '01',
                  icon: '🐄',
                  label: 'Campo',
                  desc: 'Pesagens, manejos, abastecimentos e movimentos de animais registrados no celular',
                },
                {
                  step: '02',
                  icon: '📊',
                  label: 'ERP',
                  desc: 'Dados organizados por módulo: estoque, frota, bovinocultura, compras e vendas',
                },
                {
                  step: '03',
                  icon: '💰',
                  label: 'Financeiro',
                  desc: 'DRE, fluxo de caixa e contas gerados automaticamente a partir das operações',
                },
                {
                  step: '04',
                  icon: '📊',
                  label: 'Indicadores',
                  desc: 'Painel executivo, alertas de manejo e indicadores de desempenho do rebanho',
                },
              ].map((s, i) => (
                <div
                  key={i}
                  style={{ position: 'relative', textAlign: 'center', padding: '0 16px' }}
                >
                  <div
                    style={{
                      width: 56,
                      height: 56,
                      borderRadius: 18,
                      background: 'rgba(var(--landing-brand),0.1)',
                      border: '1px solid rgba(var(--landing-brand),0.2)',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      fontSize: 26,
                      margin: '0 auto 16px',
                    }}
                  >
                    {s.icon}
                  </div>
                  <div
                    style={{
                      fontSize: 10,
                      fontWeight: 800,
                      color: 'var(--landing-glass-60)',
                      letterSpacing: '0.08em',
                      marginBottom: 6,
                    }}
                  >
                    PASSO {s.step}
                  </div>
                  <div
                    style={{
                      fontSize: 15,
                      fontWeight: 800,
                      color: 'rgb(var(--landing-text-main))',
                      marginBottom: 8,
                    }}
                  >
                    {s.label}
                  </div>
                  <div style={{ fontSize: 12, color: 'var(--landing-glass-60)', lineHeight: 1.65 }}>
                    {s.desc}
                  </div>
                </div>
              ))}
            </div>
          </div>
        </div>
      </section>

      {/* ──── WHY TAUZE ──── */}
      <section
        style={{
          padding: '100px 40px',
          background: 'var(--landing-glass-015)',
          borderTop: '1px solid var(--landing-glass-05)',
          borderBottom: '1px solid var(--landing-glass-05)',
        }}
      >
        <div
          style={{
            maxWidth: 1280,
            margin: '0 auto',
            display: 'grid',
            gridTemplateColumns: '1fr 1fr',
            gap: 80,
            alignItems: 'center',
          }}
        >
          <div>
            <div
              style={{
                fontSize: 11,
                fontWeight: 800,
                color: 'rgb(var(--landing-brand))',
                letterSpacing: '0.1em',
                marginBottom: 14,
              }}
            >
              POR QUE O TAUZE
            </div>
            <h2
              style={{
                fontSize: 'clamp(26px, 3.5vw, 42px)',
                fontWeight: 900,
                letterSpacing: '-0.03em',
                marginBottom: 20,
              }}
            >
              Construído por quem conhece o campo de perto
            </h2>
            <p
              style={{
                fontSize: 16,
                color: 'var(--landing-glass-60)',
                lineHeight: 1.75,
                marginBottom: 36,
              }}
            >
              A maioria dos ERPs foi criada para indústrias urbanas e adaptada ao agro com
              gambiarras. O Tauze nasceu para a pecuária — com lotes, pastos, carência de abate e
              custo por arroba no coração do sistema.
            </p>
            <div style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
              {[
                [
                  'Lançamentos no curral sem sinal',
                  'Pesagem em lote, manejo sanitário, trato e remanejamento ficam na fila do aparelho e sincronizam ao voltar à rede.',
                ],
                [
                  'Suporte em português real',
                  'Time de suporte brasileiro, com conhecimento do dia a dia do produtor rural.',
                ],
                [
                  'Sem telas desnecessárias',
                  'Os lançamentos de campo funcionam no celular ou tablet; financeiro e relatórios ficam melhores no computador.',
                ],
              ].map(([t, d]) => (
                <div key={t} style={{ display: 'flex', gap: 14, alignItems: 'flex-start' }}>
                  <div
                    style={{
                      width: 28,
                      height: 28,
                      borderRadius: 8,
                      background: 'rgba(var(--landing-brand),0.12)',
                      border: '1px solid rgba(var(--landing-brand),0.2)',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      flexShrink: 0,
                      marginTop: 2,
                    }}
                  >
                    <span
                      style={{ color: 'rgb(var(--landing-brand))', fontSize: 14, fontWeight: 900 }}
                    >
                      ✓
                    </span>
                  </div>
                  <div>
                    <div
                      style={{
                        fontSize: 14,
                        fontWeight: 800,
                        color: 'rgb(var(--landing-text-main))',
                        marginBottom: 4,
                      }}
                    >
                      {t}
                    </div>
                    <div
                      style={{ fontSize: 13, color: 'var(--landing-glass-60)', lineHeight: 1.6 }}
                    >
                      {d}
                    </div>
                  </div>
                </div>
              ))}
            </div>
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 14 }}>
            {[
              {
                icon: '⚡',
                title: 'Importação do rebanho',
                desc: 'Traga seus animais de planilha e comece a lançar no mesmo dia',
              },
              {
                icon: '🔒',
                title: 'Seus dados são seus',
                desc: 'Exportação dos seus dados em PDF e Excel quando quiser',
              },
              {
                icon: '📱',
                title: 'Instala no celular',
                desc: 'Aplicativo web (PWA) para Android e iPhone, sem custo adicional',
              },
              {
                icon: '🔧',
                title: 'Suporte humano',
                desc: 'Atendimento humano por WhatsApp em horário comercial',
              },
            ].map((c, i) => (
              <div
                key={i}
                style={{
                  background: 'var(--landing-glass-03)',
                  border: '1px solid var(--landing-glass-06)',
                  borderRadius: 18,
                  padding: 22,
                }}
              >
                <div style={{ fontSize: 28, marginBottom: 12 }}>{c.icon}</div>
                <div style={{ fontSize: 14, fontWeight: 800, marginBottom: 6 }}>{c.title}</div>
                <div style={{ fontSize: 12, color: 'var(--landing-glass-60)', lineHeight: 1.6 }}>
                  {c.desc}
                </div>
              </div>
            ))}
          </div>
        </div>
      </section>
    </>
  );
};
