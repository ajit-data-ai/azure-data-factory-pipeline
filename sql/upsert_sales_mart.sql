-- Synapse stored procedure: upsert raw staging data into the curated sales mart.
-- Called by the TransformSales ADF pipeline after each successful copy activity.

CREATE OR ALTER PROCEDURE [dbo].[upsert_sales_mart]
    @runDate NVARCHAR(10)
AS
BEGIN
    SET NOCOUNT ON;

    MERGE [dbo].[sales_mart] AS target
    USING (
        SELECT
            order_id,
            customer_id,
            product_id,
            CAST(order_date AS DATE)            AS order_date,
            quantity,
            unit_price,
            quantity * unit_price               AS gross_revenue,
            discount_amount,
            quantity * unit_price - discount_amount AS net_revenue,
            order_status,
            channel,
            region,
            GETUTCDATE()                        AS _loaded_at
        FROM [staging].[sales_raw]
        WHERE CAST(order_date AS DATE) = CAST(@runDate AS DATE)
    ) AS source
    ON target.order_id = source.order_id

    WHEN MATCHED AND (
        target.order_status <> source.order_status
        OR target.net_revenue <> source.net_revenue
    ) THEN UPDATE SET
        target.order_status = source.order_status,
        target.net_revenue  = source.net_revenue,
        target._loaded_at   = source._loaded_at

    WHEN NOT MATCHED BY TARGET THEN INSERT (
        order_id, customer_id, product_id, order_date,
        quantity, unit_price, gross_revenue, discount_amount,
        net_revenue, order_status, channel, region, _loaded_at
    ) VALUES (
        source.order_id, source.customer_id, source.product_id, source.order_date,
        source.quantity, source.unit_price, source.gross_revenue, source.discount_amount,
        source.net_revenue, source.order_status, source.channel, source.region, source._loaded_at
    );
END;
GO

CREATE OR ALTER PROCEDURE [dbo].[update_watermark]
    @tableName   NVARCHAR(100),
    @watermarkValue NVARCHAR(50)
AS
BEGIN
    MERGE [dbo].[pipeline_watermarks] AS target
    USING (SELECT @tableName AS table_name, @watermarkValue AS watermark_value) AS source
    ON target.table_name = source.table_name
    WHEN MATCHED THEN UPDATE SET target.watermark_value = source.watermark_value, target.updated_at = GETUTCDATE()
    WHEN NOT MATCHED THEN INSERT (table_name, watermark_value, updated_at)
         VALUES (source.table_name, source.watermark_value, GETUTCDATE());
END;
GO
