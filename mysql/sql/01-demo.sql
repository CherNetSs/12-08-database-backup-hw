CREATE DATABASE backup_demo;
USE backup_demo;

CREATE TABLE accounts (
    id INT PRIMARY KEY,
    label VARCHAR(50) NOT NULL,
    balance DECIMAL(9,2) NOT NULL
) ENGINE=InnoDB;

INSERT INTO accounts VALUES (1, 'demo-alpha', 100.00), (2, 'demo-beta', 200.00), (3, 'demo-gamma', 300.00);
