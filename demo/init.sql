CREATE DATABASE baitly_demo_identity;

CREATE SCHEMA baitly_demo_bootstrap;
CREATE TABLE baitly_demo_bootstrap.environment (name text PRIMARY KEY);
INSERT INTO baitly_demo_bootstrap.environment VALUES ('isolated-portfolio');
