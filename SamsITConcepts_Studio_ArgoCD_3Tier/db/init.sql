CREATE TABLE IF NOT EXISTS orders (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  studio text NOT NULL CHECK (studio IN ('Northstar Portraits','Maple School Photos','Harbor Studio')),
  package text NOT NULL CHECK (package IN ('Portrait','School photo','Graduation','Family')),
  quantity integer NOT NULL CHECK (quantity BETWEEN 1 AND 25),
  amount numeric(12,2) NOT NULL CHECK (amount >= 0),
  status text NOT NULL CHECK (status IN ('NEW','PROCESSING','FULFILLED')),
  created_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO orders (studio,package,quantity,amount,status) VALUES
('Northstar Portraits','Portrait',2,158.00,'FULFILLED'),
('Maple School Photos','School photo',8,312.00,'PROCESSING'),
('Harbor Studio','Graduation',1,129.00,'NEW'),
('Harbor Studio','Family',3,297.00,'FULFILLED'),
('Northstar Portraits','Graduation',2,258.00,'NEW');
