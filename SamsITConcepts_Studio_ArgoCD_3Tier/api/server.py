"""Synthetic photography studio order API; no customer PII."""
import os
from decimal import Decimal
from typing import Literal
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field
import psycopg
from psycopg.rows import dict_row

APP_VERSION = os.getenv("APP_VERSION", "v0.0.0")
PACKAGES = {"Portrait": Decimal("79.00"), "School photo": Decimal("39.00"),
            "Graduation": Decimal("129.00"), "Family": Decimal("99.00")}
STATUSES = ("NEW", "PROCESSING", "FULFILLED")
STUDIOS = ("Northstar Portraits", "Maple School Photos", "Harbor Studio")
app = FastAPI(title="Studio Analytics lab API", docs_url=None, redoc_url=None, openapi_url=None)


def connect():
    return psycopg.connect(host=os.getenv("DB_HOST", "studio-db"), port=5432,
                           dbname=os.getenv("DB_NAME", "studio"),
                           user=os.getenv("DB_USER", "studio"),
                           password=os.environ["DB_PASSWORD"],
                           connect_timeout=3, row_factory=dict_row)


class Order(BaseModel):
    studio: Literal["Northstar Portraits", "Maple School Photos", "Harbor Studio"]
    package: Literal["Portrait", "School photo", "Graduation", "Family"]
    quantity: int = Field(ge=1, le=25)


class Status(BaseModel):
    status: Literal["NEW", "PROCESSING", "FULFILLED"]


@app.get("/healthz")
def health():
    return {"status": "ok"}


@app.get("/readyz")
def ready():
    try:
        with connect() as conn:
            conn.execute("SELECT id FROM orders LIMIT 1").fetchone()
        return {"ready": True}
    except (psycopg.Error, KeyError):
        raise HTTPException(503, "Database not ready")


@app.get("/api/version")
def version():
    return {"api_version": APP_VERSION, "pod": os.getenv("HOSTNAME", "local")}


@app.get("/api/orders")
def orders():
    with connect() as conn:
        return conn.execute("SELECT id, studio, package, quantity, amount, status, created_at FROM orders ORDER BY id DESC LIMIT 100").fetchall()


@app.get("/api/summary")
def summary():
    with connect() as conn:
        return conn.execute("""
            SELECT count(*) AS total_orders,
              count(*) FILTER(WHERE status = 'NEW') AS new_orders,
              count(*) FILTER(WHERE status = 'PROCESSING') AS processing,
              count(*) FILTER(WHERE status = 'FULFILLED') AS fulfilled,
              coalesce(sum(amount),0) AS revenue,
              coalesce(sum(amount) FILTER(WHERE status='FULFILLED'),0) AS fulfilled_value
            FROM orders
        """).fetchone()


@app.post("/api/orders", status_code=201)
def create_order(order: Order):
    amount = PACKAGES[order.package] * order.quantity
    with connect() as conn:
        return conn.execute("""
            INSERT INTO orders (studio, package, quantity, amount, status)
            VALUES (%s,%s,%s,%s,'NEW')
            RETURNING id, studio, package, quantity, amount, status, created_at
        """, (order.studio, order.package, order.quantity, amount)).fetchone()


@app.patch("/api/orders/{order_id}/status")
def update_order(order_id: int, status: Status):
    with connect() as conn:
        row = conn.execute("SELECT status FROM orders WHERE id=%s FOR UPDATE", (order_id,)).fetchone()
        if row is None:
            raise HTTPException(404, "Order not found")
        allowed = {"NEW": "PROCESSING", "PROCESSING": "FULFILLED"}
        if status.status != row["status"] and allowed.get(row["status"]) != status.status:
            raise HTTPException(409, "Only NEW → PROCESSING → FULFILLED transitions are allowed")
        return conn.execute("UPDATE orders SET status=%s WHERE id=%s RETURNING id,status",
                            (status.status, order_id)).fetchone()
