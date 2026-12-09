-- ============================================
-- CleanMarket Fintech SpA - Base de Datos
-- EFT - Arquitectura Cloud ARY1102
-- ============================================

CREATE DATABASE IF NOT EXISTS cleanmarket;
USE cleanmarket;

-- Tabla de productos de higiene y limpieza
CREATE TABLE IF NOT EXISTS productos (
    id INT AUTO_INCREMENT PRIMARY KEY,
    nombre VARCHAR(255) NOT NULL,
    descripcion TEXT,
    precio DECIMAL(10,2) NOT NULL,
    stock INT NOT NULL DEFAULT 0,
    categoria VARCHAR(100),
    imagen_url VARCHAR(500),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
);

-- Tabla de ordenes
CREATE TABLE IF NOT EXISTS ordenes (
    id INT AUTO_INCREMENT PRIMARY KEY,
    order_id VARCHAR(100) NOT NULL UNIQUE,
    user_id VARCHAR(100) NOT NULL,
    total DECIMAL(10,2) NOT NULL,
    estado ENUM('pendiente', 'procesado', 'enviado', 'entregado') DEFAULT 'pendiente',
    items JSON,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    processed_at TIMESTAMP NULL,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
);

-- Datos de prueba: 5 productos de higiene y limpieza
INSERT INTO productos (nombre, descripcion, precio, stock, categoria) VALUES
('Detergente liquido 3L', 'Detergente concentrado para ropa, aroma brisa marina, rendimiento 60 lavados', 6990.00, 120, 'Detergentes'),
('Desinfectante multiuso 1L', 'Desinfectante antibacterial para superficies, elimina 99.9% de germenes', 3490.00, 200, 'Desinfectantes'),
('Jabon liquido manos 500ml', 'Jabon antibacterial con aloe vera, pH neutro, dispensador incluido', 2490.00, 150, 'Jabones'),
('Papel higienico 12 rollos', 'Papel higienico doble hoja, suave y resistente, 30 metros por rollo', 5990.00, 80, 'Papel'),
('Limpiador pisos aroma lavanda 2L', 'Limpiador multipisos con aroma lavanda, no deja residuos, brillo intenso', 3990.00, 100, 'Limpiadores');

-- 2026 - Disenador asignatura: Ignacio A. Pastenet M.
