import React from 'react';
import { Link } from 'react-router-dom';
import { Breadcrumb } from '../../../components/Navigation/Breadcrumb';
import { SeletorDeCriacao } from './SeletorDeCriacao';

/** Endereço aberto (ou criação trocada) numa tela que a criação escolhida não usa. */
export const TelaForaDaCriacao: React.FC<{ tela: string; criacao: string }> = ({
  tela,
  criacao,
}) => (
  <div className="animate-slide-up">
    <header className="page-header">
      <Breadcrumb paths={[{ label: 'Rebanho', href: '/rebanho/dashboard' }, { label: tela }]} />
      <h1 className="page-title">{tela}</h1>
      <p className="page-subtitle">Esta tela não é usada em {criacao}.</p>
      <div className="page-actions">
        <Link to="/rebanho/animal" className="glass-btn secondary">
          Ver animais
        </Link>
      </div>
    </header>
    <SeletorDeCriacao />
  </div>
);
