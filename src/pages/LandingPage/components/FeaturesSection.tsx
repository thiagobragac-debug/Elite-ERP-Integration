import React from 'react';
import { useSystemSettings } from '../../../contexts/SystemSettingsContext';

export const FeaturesSection: React.FC = () => {
  const { settings } = useSystemSettings();

  const defaultFeatures = [
    {
      icon: '🐄',
      title: 'Bovinocultura & GMD',
      desc: 'Animais, lotes, pesagens e GMD, reprodução, sanidade com carência de abate, pastos, confinamento e custo por @',
    },
    {
      icon: '🚜',
      title: 'Frota & Diesel',
      desc: 'Cadastro de máquinas, horímetro, abastecimentos, manutenção e ordens de serviço',
    },
    {
      icon: '🛒',
      title: 'Compras & Estoque',
      desc: 'Cotações, aprovação de compras, estoque mínimo, entrada de notas e controle por lote de validade',
    },
    {
      icon: '💰',
      title: 'Financeiro & Fluxo',
      desc: 'Contas a pagar e a receber, conciliação por extrato (OFX), fluxo de caixa, DRE e custo por @',
    },
    {
      icon: '🤝',
      title: 'Vendas & Embarques',
      desc: 'Clientes, pedidos e contratos de venda, registro de notas de saída e romaneios de embarque de animais',
    },
    {
      icon: '📈',
      title: 'Mercado',
      desc: 'Indicadores de preço, alertas, sazonalidade, ofertas dos compradores lançadas pela equipe e ponto de equilíbrio do lote',
    },
    {
      icon: '🛡️',
      title: 'Segurança & Auditoria',
      desc: 'Acessos por cargo e fazenda, log de auditoria e autenticação em dois fatores (MFA)',
    },
    {
      icon: '📊',
      title: 'BI & Relatórios',
      desc: 'Painel executivo, relatórios e exportações em PDF e Excel',
    },
    {
      icon: '🌾',
      title: 'LCDPR & Fisco',
      desc: 'Livro Caixa Digital do Produtor Rural (LCDPR) gerado a partir dos seus lançamentos',
    },
  ];

  const features =
    settings.landing_features && settings.landing_features.length > 0
      ? settings.landing_features
      : defaultFeatures;

  return (
    <>
      {/* ──── ALL FEATURES GRID ──── */}
      <section id="modulos" style={{ padding: '100px 40px' }}>
        <div style={{ maxWidth: 1280, margin: '0 auto' }}>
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
              MÓDULOS DO SISTEMA
            </div>
            <h2
              style={{
                fontSize: 'clamp(28px, 4vw, 46px)',
                fontWeight: 900,
                letterSpacing: '-0.03em',
                marginBottom: 16,
              }}
            >
              Uma plataforma.
              <br />
              Todos os processos do campo.
            </h2>
            <p
              style={{
                fontSize: 16,
                color: 'var(--landing-glass-60)',
                maxWidth: 520,
                margin: '0 auto',
                lineHeight: 1.7,
              }}
            >
              Da pesagem no curral ao extrato bancário, {features.length} módulos integrados em um
              fluxo contínuo para a operação rural.
            </p>
          </div>

          <div className="lp-features-grid">
            {features.map((f, i) => (
              <div key={i} className="feature-card">
                <div style={{ fontSize: 28, marginBottom: 14 }}>{f.icon}</div>
                <h3
                  style={{
                    fontSize: 15,
                    fontWeight: 800,
                    marginBottom: 8,
                    color: 'rgb(var(--landing-text-main))',
                  }}
                >
                  {f.title}
                </h3>
                <p style={{ fontSize: 13, color: 'var(--landing-glass-60)', lineHeight: 1.65 }}>
                  {f.desc}
                </p>
              </div>
            ))}
          </div>
        </div>
      </section>
    </>
  );
};
