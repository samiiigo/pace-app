"""Use a migration-only DSN; never share it with API or worker replicas."""
import os

from alembic import context
from sqlalchemy import create_engine, pool

dsn = os.environ.get("PACE_SYNC_MIGRATION_DSN")
if not dsn:
    raise RuntimeError("Set PACE_SYNC_MIGRATION_DSN before running migrations")
if dsn.startswith("postgresql://"):
    dsn = dsn.replace("postgresql://", "postgresql+psycopg://", 1)

if context.is_offline_mode():
    context.configure(url=dsn, literal_binds=True, version_table="pace_sync_alembic_version", version_table_schema="public")
    with context.begin_transaction():
        context.run_migrations()
else:
    engine = create_engine(dsn, poolclass=pool.NullPool, hide_parameters=True, connect_args={"prepare_threshold": None})
    with engine.connect() as connection:
        context.configure(connection=connection, version_table="pace_sync_alembic_version", version_table_schema="public")
        with context.begin_transaction():
            context.run_migrations()
    engine.dispose()
