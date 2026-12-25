alter table public.categories
    add column parent_id uuid references public.categories (id) on delete restrict;

create index categories_parent_id_idx on public.categories (parent_id);

do $$
declare
    category_taxonomy jsonb := $taxonomy$
[
  {
    "name": "Information Technology",
    "slug": "information-technology",
    "subcategories": [
      "Computer Fundamentals",
      "Computer Hardware and Maintenance",
      "IT Support and Helpdesk",
      "Software Development",
      "Programming and Coding",
      "Web Development",
      "Mobile App Development",
      "Database Management",
      "Computer Networking",
      "Cybersecurity",
      "Ethical Hacking",
      "Cloud Computing",
      "Artificial Intelligence",
      "Machine Learning",
      "Data Science and Analytics",
      "Information Systems",
      "Game Development",
      "Blockchain and Emerging Technologies",
      "IT Project Management",
      "Digital Transformation"
    ]
  },
  {
    "name": "Digital Skills & Productivity",
    "slug": "digital-skills-productivity",
    "subcategories": [
      "Google Workspace",
      "Microsoft 365",
      "Excel Fundamentals",
      "Excel Advanced",
      "PowerPoint",
      "Word Processing",
      "Google Docs and Sheets",
      "Email and Calendar Management",
      "Digital Collaboration",
      "Online Research",
      "Digital Citizenship",
      "Internet and Browser Skills",
      "File Management and Cloud Storage",
      "Typing and Keyboard Skills",
      "PDF Tools and Document Management",
      "Digital Presentation Skills",
      "Cyber Hygiene and Online Safety",
      "AI Tools for Everyday Productivity",
      "Digital Communication",
      "Remote Team Productivity"
    ]
  },
  {
    "name": "Business & Entrepreneurship",
    "slug": "business-entrepreneurship",
    "subcategories": [
      "Entrepreneurship Fundamentals",
      "Business Plan Development",
      "Starting a Business",
      "Small Business Management",
      "Business Administration",
      "Business Strategy",
      "Business Development",
      "Business Communication",
      "Business Model Design",
      "Business Innovation",
      "Business Operations",
      "E-commerce",
      "Online Business",
      "Social Enterprise",
      "Franchising",
      "Business Research and Feasibility Studies",
      "Customer Service",
      "Customer Relationship Management",
      "Procurement and Purchasing",
      "Supply Chain Management",
      "Inventory Management",
      "Quality Management",
      "Risk Management"
    ]
  },
  {
    "name": "Management & Leadership",
    "slug": "management-leadership",
    "subcategories": [
      "Leadership Skills",
      "General Management",
      "Human Resource Management",
      "Project Management",
      "Operations Management",
      "Strategic Management",
      "Office Administration",
      "Supervisory Management",
      "Team Management",
      "Change Management",
      "Performance Management",
      "Conflict Management",
      "Time and Resource Management",
      "Logistics Management",
      "Warehouse Management",
      "Facilities Management",
      "Business Process Management",
      "Organisational Development",
      "Corporate Governance"
    ]
  },
  {
    "name": "Accounting, Finance & Banking",
    "slug": "accounting-finance-banking",
    "subcategories": [
      "Accounting Fundamentals",
      "Bookkeeping",
      "Financial Management",
      "Managerial Accounting",
      "Financial Reporting",
      "Taxation",
      "Auditing",
      "Payroll Management",
      "Banking",
      "Investment Fundamentals",
      "Insurance",
      "Microfinance",
      "Personal Finance",
      "Financial Analysis",
      "Budgeting and Forecasting",
      "Credit Management",
      "Financial Risk Management"
    ]
  },
  {
    "name": "Financial Literacy & Financial Technology",
    "slug": "financial-literacy-fintech",
    "subcategories": [
      "Financial Literacy",
      "Savings and Budgeting",
      "Debt Management",
      "Personal Money Management",
      "Mobile Money",
      "Digital Banking",
      "Financial Inclusion",
      "Digital Payments",
      "FinTech Innovation",
      "Microfinance",
      "Digital Financial Safety",
      "Responsible Borrowing",
      "Small Business Financial Records",
      "Mobile and Agent Banking"
    ]
  },
  {
    "name": "Sales & Marketing",
    "slug": "sales-marketing",
    "subcategories": [
      "Marketing Fundamentals",
      "Digital Marketing",
      "Social Media Marketing",
      "Content Marketing",
      "Search Engine Optimisation (SEO)",
      "Search Engine Marketing (SEM)",
      "Email Marketing",
      "Affiliate Marketing",
      "Marketing Management",
      "Marketing Strategy",
      "Brand Management",
      "Advertising",
      "Public Relations",
      "Market Research",
      "Consumer Behaviour",
      "Sales Management",
      "Sales Techniques",
      "Retail Sales",
      "Customer Acquisition",
      "Lead Generation",
      "E-commerce Marketing",
      "Marketing Analytics"
    ]
  },
  {
    "name": "Freelancing & Online Income",
    "slug": "freelancing-online-income",
    "subcategories": [
      "Freelancing Fundamentals",
      "Upwork",
      "Fiverr",
      "Virtual Assistance",
      "Remote Work",
      "Online Business",
      "Digital Products",
      "Online Selling",
      "Content Monetisation",
      "Personal Branding",
      "Portfolio Development",
      "Client Communication",
      "Proposal and Bid Writing",
      "Freelance Pricing and Invoicing",
      "Remote Customer Support",
      "Creator Economy",
      "Online Tutoring",
      "Digital Service Businesses"
    ]
  },
  {
    "name": "Personal Development & Employability",
    "slug": "personal-development-employability",
    "subcategories": [
      "Communication Skills",
      "Personal Effectiveness",
      "Time Management",
      "Self-Management",
      "Emotional Intelligence",
      "Critical Thinking",
      "Problem Solving",
      "Decision Making",
      "Creativity and Innovation",
      "Public Speaking",
      "Confidence Building",
      "Goal Setting",
      "Stress Management",
      "Motivation",
      "Negotiation Skills",
      "Interpersonal Skills",
      "Professional Development",
      "Workplace Readiness",
      "Career Development",
      "CV and Resume Writing",
      "Interview Skills",
      "Job Search Skills",
      "Workplace Ethics"
    ]
  },
  {
    "name": "Language & Communication",
    "slug": "language-communication",
    "subcategories": [
      "English Language",
      "English Grammar",
      "English Vocabulary",
      "English Writing",
      "English Speaking and Listening",
      "Business English",
      "Academic English",
      "Professional Communication",
      "French",
      "Spanish",
      "German",
      "Japanese",
      "Chinese",
      "Arabic",
      "Italian",
      "Other Foreign Languages",
      "Translation and Interpretation",
      "Language Teaching",
      "Sign Language"
    ]
  },
  {
    "name": "Teaching, Education & Academics",
    "slug": "teaching-education-academics",
    "subcategories": [
      "Teaching Methods",
      "Educational Psychology",
      "Classroom Management",
      "Curriculum Development",
      "Lesson Planning",
      "Educational Leadership",
      "Early Childhood Education",
      "Primary Education",
      "Secondary Education",
      "Special Needs Education",
      "Adult Education",
      "Online Teaching",
      "Instructional Design",
      "Assessment and Evaluation",
      "Teacher Training",
      "Educational Technology",
      "Academic Writing",
      "Research Methods",
      "Mathematics",
      "Science",
      "Humanities",
      "History",
      "Geography",
      "Sociology",
      "Philosophy"
    ]
  },
  {
    "name": "Health & Wellbeing",
    "slug": "health-wellbeing",
    "subcategories": [
      "Nursing",
      "Patient Care",
      "First Aid and Emergency Care",
      "Healthcare Administration",
      "Medical Science",
      "Human Anatomy and Physiology",
      "Mental Health Awareness",
      "Psychology",
      "Counselling Skills",
      "Nutrition and Dietetics",
      "Health and Fitness",
      "Public Health",
      "Community Health",
      "Caregiving and Elderly Care",
      "Disability Care",
      "Occupational Health and Safety",
      "Dental Health",
      "Health Education",
      "Disease Prevention and Control",
      "Workplace Wellbeing"
    ]
  },
  {
    "name": "Vocational & Technical Skills",
    "slug": "vocational-technical-skills",
    "subcategories": [
      "Tailoring and Garment Making",
      "Fashion Design",
      "Pattern Drafting and Cutting",
      "Hairdressing",
      "Barbering",
      "Beauty Therapy",
      "Nail Technology",
      "Makeup Artistry",
      "Electrical Installation",
      "Plumbing",
      "Welding and Fabrication",
      "Motor Vehicle Repair",
      "Motorcycle Repair",
      "Refrigeration and Air Conditioning",
      "Mobile Phone Repair",
      "Computer Repair",
      "Home Appliance Repair",
      "Carpentry and Joinery",
      "Masonry and Bricklaying",
      "Painting and Decoration",
      "Solar Installation and Maintenance",
      "Electronics Repair",
      "Bicycle Repair",
      "Practical Workshop Safety"
    ]
  },
  {
    "name": "Engineering & Construction",
    "slug": "engineering-construction",
    "subcategories": [
      "Civil Engineering",
      "Mechanical Engineering",
      "Electrical Engineering",
      "Electronics Engineering",
      "Chemical Engineering",
      "Structural Engineering",
      "Environmental Engineering",
      "Industrial Engineering",
      "Construction Management",
      "Building Technology",
      "Architecture and Design",
      "Surveying",
      "Computer-Aided Design (CAD)",
      "Maintenance Engineering",
      "Renewable Energy",
      "Occupational Safety",
      "Road and Infrastructure Construction",
      "Quantity Surveying"
    ]
  },
  {
    "name": "Agriculture & Agribusiness",
    "slug": "agriculture-agribusiness",
    "subcategories": [
      "Crop Production",
      "Soil Science and Soil Management",
      "Agribusiness Management",
      "Animal Husbandry",
      "Poultry Farming",
      "Dairy Farming",
      "Pig Farming",
      "Fish Farming and Aquaculture",
      "Horticulture",
      "Organic Farming",
      "Agroforestry",
      "Irrigation and Water Management",
      "Farm Mechanisation",
      "Post-Harvest Handling",
      "Food Processing and Preservation",
      "Agricultural Marketing",
      "Climate-Smart Agriculture",
      "Agricultural Finance",
      "Cooperative Management"
    ]
  },
  {
    "name": "Hospitality, Tourism & Food Services",
    "slug": "hospitality-tourism-food-services",
    "subcategories": [
      "Hotel Management",
      "Front Office Operations",
      "Housekeeping",
      "Food and Beverage Service",
      "Catering",
      "Food Preparation and Cooking",
      "Baking and Pastry",
      "Food Safety and Hygiene",
      "Restaurant Management",
      "Event Planning",
      "Tourism Management",
      "Travel Operations",
      "Customer Experience in Hospitality",
      "Barista Skills",
      "Hospitality Entrepreneurship"
    ]
  },
  {
    "name": "Community Development & Social Impact",
    "slug": "community-development-social-impact",
    "subcategories": [
      "Community Development",
      "Project Planning",
      "NGO Management",
      "Nonprofit Management",
      "Fundraising",
      "Grant Writing",
      "Monitoring and Evaluation",
      "Social Impact Assessment",
      "Youth Development",
      "Community Leadership",
      "Volunteer Management",
      "Community Mobilisation",
      "Advocacy and Campaigning",
      "Gender and Social Inclusion",
      "Disability Inclusion",
      "Child Protection and Safeguarding",
      "Humanitarian Project Management",
      "Participatory Development",
      "Community Needs Assessment",
      "Report Writing for NGOs"
    ]
  },
  {
    "name": "Law, Governance & Public Administration",
    "slug": "law-governance-public-administration",
    "subcategories": [
      "Introduction to Law",
      "Business Law",
      "Employment and Labour Law",
      "Human Rights",
      "Public Administration",
      "Public Policy",
      "Local Government",
      "Governance and Accountability",
      "Compliance",
      "Data Protection and Privacy",
      "Contract Management",
      "Legal Research",
      "Civic Education",
      "Records Management"
    ]
  },
  {
    "name": "Environment, Climate & Sustainability",
    "slug": "environment-climate-sustainability",
    "subcategories": [
      "Environmental Awareness",
      "Climate Change",
      "Climate Adaptation",
      "Environmental Management",
      "Waste Management and Recycling",
      "Water and Sanitation",
      "Renewable Energy",
      "Energy Efficiency",
      "Biodiversity Conservation",
      "Natural Resource Management",
      "Environmental Impact Assessment",
      "Sustainable Business",
      "Disaster Risk Reduction",
      "Green Entrepreneurship"
    ]
  },
  {
    "name": "Science & Mathematics",
    "slug": "science-mathematics",
    "subcategories": [
      "Biology",
      "Chemistry",
      "Physics",
      "Environmental Science",
      "General Science",
      "Mathematics Fundamentals",
      "Algebra",
      "Geometry",
      "Statistics",
      "Applied Mathematics",
      "Scientific Research",
      "Laboratory Skills"
    ]
  },
  {
    "name": "Arts, Media & Creative Design",
    "slug": "arts-media-creative-design",
    "subcategories": [
      "Graphic Design",
      "Digital Illustration",
      "Photography",
      "Video Production",
      "Video Editing",
      "Animation",
      "Journalism",
      "Creative Writing",
      "Content Creation",
      "Audio Production",
      "Music Fundamentals",
      "Publishing",
      "UI and UX Design",
      "Brand and Visual Identity",
      "Creative Entrepreneurship"
    ]
  },
  {
    "name": "Transportation, Logistics & Supply Chain",
    "slug": "transportation-logistics-supply-chain",
    "subcategories": [
      "Transport Management",
      "Fleet Management",
      "Driving and Road Safety",
      "Logistics Management",
      "Warehousing",
      "Inventory and Stock Control",
      "Distribution Management",
      "Supply Chain Fundamentals",
      "Import and Export",
      "Clearing and Forwarding",
      "Procurement",
      "Last-Mile Delivery"
    ]
  },
  {
    "name": "Lifestyle & Practical Life Skills",
    "slug": "lifestyle-practical-life-skills",
    "subcategories": [
      "Home Management",
      "Cooking Skills",
      "Personal Grooming",
      "Fashion and Style",
      "Parenting Skills",
      "Home Gardening",
      "Basic Home Maintenance",
      "Consumer Awareness",
      "Personal Safety",
      "Practical Everyday Skills"
    ]
  }
]
$taxonomy$::jsonb;
begin
    insert into public.categories (name, slug, description, parent_id)
    select item.value ->> 'name', item.value ->> 'slug', '', null
    from jsonb_array_elements(category_taxonomy) as item(value)
    on conflict (slug) do update
    set name = excluded.name,
        description = excluded.description,
        parent_id = null,
        updated_at = now();

    insert into public.categories (name, slug, description, parent_id)
    select child.name,
           parent.slug || '-' || trim(both '-' from regexp_replace(lower(child.name), '[^a-z0-9]+', '-', 'g')),
           '',
           parent.id
    from jsonb_array_elements(category_taxonomy) as item(value)
    cross join lateral jsonb_array_elements_text(item.value -> 'subcategories') as child(name)
    join public.categories parent on parent.slug = item.value ->> 'slug'
    on conflict (slug) do update
    set name = excluded.name,
        description = excluded.description,
        parent_id = excluded.parent_id,
        updated_at = now();

    with legacy_categories (legacy_name, legacy_slug, target_slug) as (
        values
            ('ai & machine learning', 'ai-machine-learning', 'information-technology-artificial-intelligence'),
            ('ai and machine learning', 'ai-and-machine-learning', 'information-technology-artificial-intelligence'),
            ('computer basics', 'computer-basics', 'information-technology-computer-fundamentals'),
            ('computer fundamentals', 'computer-fundamentals', 'information-technology-computer-fundamentals')
    )
    update public.course course
    set category_id = target.id
    from public.categories old_category
    join legacy_categories legacy
      on lower(old_category.name) = legacy.legacy_name
      or lower(old_category.slug) = legacy.legacy_slug
    join public.categories target on target.slug = legacy.target_slug
    where course.category_id = old_category.id;

    with legacy_categories (legacy_name, legacy_slug, target_slug) as (
        values
            ('ai & machine learning', 'ai-machine-learning', 'information-technology-artificial-intelligence'),
            ('ai and machine learning', 'ai-and-machine-learning', 'information-technology-artificial-intelligence'),
            ('computer basics', 'computer-basics', 'information-technology-computer-fundamentals'),
            ('computer fundamentals', 'computer-fundamentals', 'information-technology-computer-fundamentals')
    )
    delete from public.categories old_category
    using legacy_categories legacy, public.categories target
    where (lower(old_category.name) = legacy.legacy_name
       or lower(old_category.slug) = legacy.legacy_slug)
      and target.slug = legacy.target_slug
      and old_category.id <> target.id
      and not exists (
          select 1 from public.course course where course.category_id = old_category.id
      );
end
$$;
