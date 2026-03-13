-- Tabulka 1: data pro Českou republiku (hlavní tabulka)
DROP TABLE IF EXISTS t_aneta_pipalova_project_sql_primary_final;

CREATE TABLE t_aneta_pipalova_project_SQL_primary_final AS
WITH avg_payroll AS (
    SELECT
        cp.payroll_year AS year,
        AVG(cp.value::numeric) AS avg_salary
    FROM czechia_payroll cp
    GROUP BY cp.payroll_year
),
avg_food_price AS (
    SELECT
        EXTRACT(YEAR FROM p.date_from)::int AS year,
        AVG(p.value::numeric) AS avg_food_price
    FROM czechia_price p
    GROUP BY EXTRACT(YEAR FROM p.date_from)
)
SELECT
    p.year,
    p.avg_salary,
    f.avg_food_price
FROM avg_payroll p
JOIN avg_food_price f ON f.year = p.year
ORDER BY p.year;

SELECT * FROM t_aneta_pipalova_project_sql_primary_final;

-- Tabulka 2: dodatečná data pro další evropské státy
DROP TABLE IF EXISTS t_aneta_pipalova_project_SQL_secondary_final;


CREATE TABLE t_aneta_pipalova_project_SQL_secondary_final AS
WITH gdp_change AS (
    SELECT
        e.country,
        e.year,
        e.gdp::numeric AS gdp,
        (e.gdp::numeric - LAG(e.gdp::numeric) OVER (PARTITION BY e.country ORDER BY e.year)) AS gdp_diff
    FROM economies e
    WHERE e.country = 'European Union'
),
avg_payroll AS (
    SELECT
        'European Union' AS country,
        cp.payroll_year AS year,
        AVG(cp.value::numeric) AS avg_salary
    FROM czechia_payroll cp
    GROUP BY cp.payroll_year
),
avg_food_price AS (
    SELECT
        'European Union' AS country,
        EXTRACT(YEAR FROM p.date_from) AS year,
        AVG(p.value::numeric) AS avg_food_price
    FROM czechia_price p
    GROUP BY EXTRACT(YEAR FROM p.date_from)
)
SELECT
    g.country,
    g.year,
    ROUND(g.gdp, 2) AS gdp,
    ROUND(g.gdp_diff, 2) AS gdp_diff,
    ROUND(a.avg_salary, 2) AS avg_salary,
    ROUND(f.avg_food_price, 2) AS avg_food_price
FROM gdp_change g
LEFT JOIN avg_payroll a ON a.country = g.country AND a.year = g.year
LEFT JOIN avg_food_price f ON f.country = g.country AND f.year = g.year
ORDER BY g.year;

SELECT * FROM t_aneta_pipalova_project_SQL_secondary_final;



/* 1.Rostou v průběhu let mzdy ve všech odvětvích, nebo v některých klesají?
 * --> Ve většině odvětví mzdy alespoň nějaký rok ve vybraném období klesaly.
  Vyjímkou jsou odvětví: Ostatní činosti a Zdravotní a sociální péče. */

SELECT
    industry,
    year,
    avg_wage,
    avg_wage - LAG(avg_wage) OVER (
        PARTITION BY industry
        ORDER BY year
    ) AS wage_change
FROM (
    SELECT
        ib.name AS industry,
        cp.payroll_year AS year,
        AVG(cp.value) AS avg_wage
    FROM czechia_payroll cp
    JOIN czechia_payroll_industry_branch ib
        ON cp.industry_branch_code = ib.code
    WHERE
        cp.value_type_code = 5958
        AND cp.unit_code = 200
        AND cp.calculation_code = 200
    GROUP BY
        ib.name,
        cp.payroll_year
) wages
ORDER BY
    industry,
    YEAR ;

/*2.Kolik je možné si koupit litrů mléka a kilogramů chleba 
 za první a poslední srovnatelné období v dostupných datech cen a mezd?
 --> V prvním srovnatelném období (rok 2006) bylo možné si z průměrné mzdy pořídit přibližně 1 308 kg chleba
 a 1 460 litrů mléka, zatímco v posledním období (rok 2018) to bylo přibližně 1 363 kg chleba 
 a 1 667 litrů mléka. Dostupnost obou potravin se tak v posledním sledovaném roce oproti prvnímu zvýšila.*/
SELECT
    wages.year,
    prices.food,
    wages.avg_wage,
    prices.avg_price,
    ROUND((wages.avg_wage / prices.avg_price)::numeric, 2) AS purchasable_amount
FROM
    (
        SELECT
            payroll_year AS year,
            ROUND(AVG(value)::numeric, 2) AS avg_wage
        FROM czechia_payroll
        WHERE value_type_code = 5958
          AND unit_code = 200
          AND calculation_code = 200
        GROUP BY payroll_year
    ) wages
JOIN
    (
        SELECT
            EXTRACT(YEAR FROM cp.date_from) AS year,
            pc.name AS food,
            ROUND(AVG(cp.value)::numeric, 2) AS avg_price
        FROM czechia_price cp
        JOIN czechia_price_category pc
            ON cp.category_code = pc.code
        WHERE pc.name IN (
            'Mléko polotučné pasterované',
            'Chléb konzumní kmínový'
        )
        GROUP BY EXTRACT(YEAR FROM cp.date_from), pc.name
    ) prices
ON wages.year = prices.year
ORDER BY
    prices.food,
    wages.year;    


/*3.Která kategorie potravin zdražuje nejpomaleji (je u ní nejnižší percentuální meziroční nárůst)? 
 Nejnižší procentuální meziroční nárůst má cukr krystal --> */

SELECT
    food,
    AVG(yearly_pct_growth) AS avg_yearly_growth_pct
FROM (
    SELECT
        pc.name AS food,
        EXTRACT(YEAR FROM cp.date_from) AS year,
        (AVG(cp.value)
         - LAG(AVG(cp.value)) OVER (
                PARTITION BY pc.name
                ORDER BY EXTRACT(YEAR FROM cp.date_from)
           )
        )
        / LAG(AVG(cp.value)) OVER (
                PARTITION BY pc.name
                ORDER BY EXTRACT(YEAR FROM cp.date_from)
          ) * 100 AS yearly_pct_growth
    FROM czechia_price cp
    JOIN czechia_price_category pc
        ON cp.category_code = pc.code
    GROUP BY
        pc.name,
        EXTRACT(YEAR FROM cp.date_from)
) t
WHERE yearly_pct_growth IS NOT NULL
GROUP BY food
ORDER BY avg_yearly_growth_pct
LIMIT 1;


/* 4.Existuje rok, ve kterém byl meziroční nárůst cen potravin výrazně vyšší než růst mezd (větší než 10 %)?
 ---> V dostupných datech nebyl nalezen rok, ve kterém by meziroční růst cen potravin
  převýšil růst mezd o více než 10 %. */
SELECT
    p.year,
    p.price_pct_growth,
    w.wage_pct_growth,
    p.price_pct_growth - w.wage_pct_growth AS difference_pct
FROM
(
    -- meziroční růst cen potravin
    SELECT
        year,
        (avg_price - LAG(avg_price) OVER (ORDER BY year))
        / LAG(avg_price) OVER (ORDER BY year) * 100 AS price_pct_growth
    FROM (
        SELECT
            EXTRACT(YEAR FROM cp.date_from) AS year,
            AVG(cp.value) AS avg_price
        FROM czechia_price cp
        GROUP BY EXTRACT(YEAR FROM cp.date_from)
    ) prices
) p
JOIN
(
    -- meziroční růst mezd
    SELECT
        year,
        (avg_wage - LAG(avg_wage) OVER (ORDER BY year))
        / LAG(avg_wage) OVER (ORDER BY year) * 100 AS wage_pct_growth
    FROM (
        SELECT
            cp.payroll_year AS year,
            AVG(cp.value) AS avg_wage
        FROM czechia_payroll cp
        WHERE cp.value_type_code = 5958
          AND cp.unit_code = 200
          AND cp.calculation_code = 200
        GROUP BY cp.payroll_year
    ) wages
) w
ON p.year = w.year
WHERE
    p.price_pct_growth IS NOT NULL
    AND w.wage_pct_growth IS NOT NULL
    AND (p.price_pct_growth - w.wage_pct_growth) > 10
ORDER BY difference_pct DESC;

/* 5. Má výška HDP vliv na změny ve mzdách a cenách potravin? 
 Neboli, pokud HDP vzroste výrazněji v jednom roce, projeví se to 
 na cenách potravin či mzdách ve stejném nebo následujícím roce 
 výraznějším růstem?
 --> Ano, výška HDP má částečný vliv na mzdy a ceny potravin, 
 ale ne vždy přímo. Silný růst HDP často vede k vyšším mzdám a 
 někdy i k růstu cen potravin, přičemž efekt se může projevit hned
 nebo s jednoročním zpožděním. */

WITH gdp_change AS (
    SELECT
        e.year,
        e.gdp::numeric AS gdp,
        ROUND(
            ((e.gdp - LAG(e.gdp) OVER (ORDER BY e.year)) / 
            LAG(e.gdp) OVER (ORDER BY e.year) * 100)::numeric, 2
        ) AS gdp_pct_change
    FROM economies e
    WHERE e.country = 'Czech Republic'
),
avg_payroll AS (
    SELECT
        cp.payroll_year AS year,
        ROUND(AVG(cp.value)::numeric, 2) AS avg_salary,
        ROUND(
            ((AVG(cp.value) - LAG(AVG(cp.value)) OVER (ORDER BY cp.payroll_year)) / 
            LAG(AVG(cp.value)) OVER (ORDER BY cp.payroll_year) * 100)::numeric, 2
        ) AS salary_pct_change
    FROM czechia_payroll cp
    GROUP BY cp.payroll_year
),
avg_food_price AS (
    SELECT
        EXTRACT(YEAR FROM p.date_from)::int AS year,
        ROUND(AVG(p.value)::numeric, 2) AS avg_food_price,
        ROUND(
            ((AVG(p.value) - LAG(AVG(p.value)) OVER (ORDER BY EXTRACT(YEAR FROM p.date_from))) / 
            LAG(AVG(p.value)) OVER (ORDER BY EXTRACT(YEAR FROM p.date_from)) * 100)::numeric, 2
        ) AS food_price_pct_change
    FROM czechia_price p
    GROUP BY EXTRACT(YEAR FROM p.date_from)
)
SELECT
    g.year,
    g.gdp,
    g.gdp_pct_change,
    a.avg_salary,
    a.salary_pct_change,
    LEAD(a.salary_pct_change) OVER (ORDER BY g.year) AS salary_change_next_year,
    f.avg_food_price,
    f.food_price_pct_change,
    LEAD(f.food_price_pct_change) OVER (ORDER BY g.year) AS food_price_change_next_year
FROM gdp_change g
LEFT JOIN avg_payroll a ON a.year = g.year
LEFT JOIN avg_food_price f ON f.year = g.year
ORDER BY g.year;
