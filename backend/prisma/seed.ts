import { PrismaClient, Emotion, Difficulty } from '@prisma/client';

const prisma = new PrismaClient();

interface GeoSeedCountry {
  code: string;
  name: string;
  states: {
    code: string;
    name: string;
    districts: string[];
  }[];
}

const GEO_DATA: GeoSeedCountry[] = [
  {
    code: 'IN',
    name: 'India',
    states: [
      {
        code: 'TN',
        name: 'Tamil Nadu',
        districts: [
          'Chennai', 'Coimbatore', 'Madurai', 'Tiruchirappalli', 'Salem',
          'Tirunelveli', 'Erode', 'Vellore', 'Thoothukudi', 'Dindigul',
          'Thanjavur', 'Kancheepuram', 'Chengalpattu', 'Tiruppur', 'Cuddalore',
          'Villupuram', 'Nagercoil (Kanyakumari)', 'Karur', 'Namakkal', 'Krishnagiri',
          'Dharmapuri', 'Sivaganga', 'Virudhunagar', 'Ramanathapuram', 'Nagapattinam',
          'Theni', 'Pudukkottai', 'Nilgiris', 'Tiruvannamalai', 'Tiruvallur',
        ],
      },
      {
        code: 'KA',
        name: 'Karnataka',
        districts: [
          'Bengaluru Urban', 'Bengaluru Rural', 'Mysuru', 'Mangaluru (Dakshina Kannada)',
          'Hubballi-Dharwad', 'Belagavi', 'Kalaburagi', 'Shivamogga', 'Tumakuru', 'Udupi',
        ],
      },
      {
        code: 'KL',
        name: 'Kerala',
        districts: [
          'Thiruvananthapuram', 'Ernakulam', 'Kozhikode', 'Thrissur', 'Kollam',
          'Alappuzha', 'Palakkad', 'Malappuram', 'Kannur', 'Kottayam',
        ],
      },
      {
        code: 'MH',
        name: 'Maharashtra',
        districts: [
          'Mumbai City', 'Mumbai Suburban', 'Pune', 'Nagpur', 'Thane',
          'Nashik', 'Chhatrapati Sambhajinagar', 'Solapur', 'Kolhapur', 'Satara',
        ],
      },
      {
        code: 'DL',
        name: 'Delhi',
        districts: [
          'Central Delhi', 'New Delhi', 'North Delhi', 'South Delhi',
          'East Delhi', 'West Delhi', 'North East Delhi', 'South West Delhi',
        ],
      },
      {
        code: 'AP',
        name: 'Andhra Pradesh',
        districts: [
          'Visakhapatnam', 'Vijayawada (NTR)', 'Guntur', 'Tirupati', 'Kurnool',
          'Nellore', 'Kakinada', 'Rajahmundry (East Godavari)', 'Anantapur',
        ],
      },
      {
        code: 'TS',
        name: 'Telangana',
        districts: [
          'Hyderabad', 'Rangareddy', 'Medchal-Malkajgiri', 'Warangal',
          'Nizamabad', 'Khammam', 'Karimnagar', 'Nalgonda',
        ],
      },
      {
        code: 'GJ',
        name: 'Gujarat',
        districts: ['Ahmedabad', 'Surat', 'Vadodara', 'Rajkot', 'Gandhinagar', 'Bhavnagar'],
      },
      {
        code: 'WB',
        name: 'West Bengal',
        districts: ['Kolkata', 'Howrah', 'North 24 Parganas', 'Darjeeling', 'Siliguri', 'Hooghly'],
      },
      {
        code: 'UP',
        name: 'Uttar Pradesh',
        districts: ['Lucknow', 'Noida (Gautam Buddha Nagar)', 'Ghaziabad', 'Varanasi', 'Agra', 'Kanpur Nagar', 'Prayagraj'],
      },
      {
        code: 'PY',
        name: 'Puducherry',
        districts: ['Puducherry', 'Karaikal', 'Mahe', 'Yanam'],
      },
    ],
  },
  {
    code: 'US',
    name: 'United States',
    states: [
      {
        code: 'CA',
        name: 'California',
        districts: ['Los Angeles County', 'San Francisco County', 'Santa Clara County', 'San Diego County', 'Alameda County'],
      },
      {
        code: 'NY',
        name: 'New York',
        districts: ['New York County', 'Kings County', 'Queens County', 'Bronx County', 'Nassau County'],
      },
      {
        code: 'TX',
        name: 'Texas',
        districts: ['Harris County', 'Dallas County', 'Travis County', 'Bexar County', 'Tarrant County'],
      },
      {
        code: 'WA',
        name: 'Washington',
        districts: ['King County', 'Pierce County', 'Snohomish County', 'Spokane County'],
      },
    ],
  },
  {
    code: 'GB',
    name: 'United Kingdom',
    states: [
      {
        code: 'ENG',
        name: 'England',
        districts: ['Greater London', 'Greater Manchester', 'West Midlands', 'West Yorkshire', 'Merseyside'],
      },
      {
        code: 'SCT',
        name: 'Scotland',
        districts: ['City of Edinburgh', 'Glasgow City', 'Aberdeen City', 'Dundee City'],
      },
    ],
  },
  {
    code: 'SG',
    name: 'Singapore',
    states: [
      {
        code: 'SG-01',
        name: 'Central Singapore',
        districts: ['Downtown Core', 'Orchard', 'Novena', 'Toa Payoh', 'Bukit Merah'],
      },
      {
        code: 'SG-02',
        name: 'North East',
        districts: ['Ang Mo Kio', 'Hougang', 'Punggol', 'Sengkang', 'Serangoon'],
      },
    ],
  },
  {
    code: 'AE',
    name: 'United Arab Emirates',
    states: [
      {
        code: 'DU',
        name: 'Dubai',
        districts: ['Deira', 'Bur Dubai', 'Jumeirah', 'Dubai Marina', 'Business Bay'],
      },
      {
        code: 'AZ',
        name: 'Abu Dhabi',
        districts: ['Abu Dhabi City', 'Al Ain', 'Al Dhafra'],
      },
    ],
  },
];

const SCENARIOS = [
  {
    industry: 'E-Commerce',
    title: 'Double-Charged Order & Delayed Refund',
    issue: 'Customer was charged twice for an electronics order and has waited 10 days with no refund.',
    initialEmotion: Emotion.ANGRY,
    difficulty: Difficulty.HARD,
    systemPromptContext:
      'You ordered a laptop 10 days ago and your bank statement shows two charges of ₹54,999. Support promised a refund in 3 days. You are angry and demand an immediate resolution.',
  },
  {
    industry: 'Telecom',
    title: 'Repeated Broadband Outage During Work',
    issue: 'Customer internet keeps dropping during client calls and previous tickets were closed without fixing.',
    initialEmotion: Emotion.FRUSTRATED,
    difficulty: Difficulty.MEDIUM,
    systemPromptContext:
      'Your fiber broadband has disconnected four times this week during important remote meetings. Two previous tickets were marked resolved without anyone visiting.',
  },
  {
    industry: 'Banking',
    title: 'Blocked Debit Card While Traveling',
    issue: 'Customer card was declined at a hotel check-in and they are worried about being stranded.',
    initialEmotion: Emotion.SAD,
    difficulty: Difficulty.MEDIUM,
    systemPromptContext:
      'You are traveling for a family emergency and your debit card was suddenly blocked at the hotel desk. You feel overwhelmed and anxious.',
  },
  {
    industry: 'Food Delivery',
    title: 'Late Order & Missing Items',
    issue: 'Order arrived 45 minutes late and two main dishes are missing while guests are waiting.',
    initialEmotion: Emotion.IMPATIENT,
    difficulty: Difficulty.EASY,
    systemPromptContext:
      'You have guests at home waiting for dinner. The delivery is 45 minutes late and missing two biryanis. You want an immediate fix and have no time for long scripts.',
  },
  {
    industry: 'SaaS / Cloud',
    title: 'Confusing Annual Billing Renewal',
    issue: 'Customer does not understand why their invoice increased after adding team seats mid-cycle.',
    initialEmotion: Emotion.CONFUSED,
    difficulty: Difficulty.EASY,
    systemPromptContext:
      'You received a prorated invoice after adding 3 teammates last week and cannot understand the line items. You need a clear, patient explanation.',
  },
  {
    industry: 'Hospitality',
    title: 'Anniversary Suite Upgrade Appreciation',
    issue: 'Customer is delighted with their stay and wants to inquire about extending by two nights.',
    initialEmotion: Emotion.HAPPY,
    difficulty: Difficulty.EASY,
    systemPromptContext:
      'You are celebrating your anniversary and loved the welcome setup. You are cheerful and want to check if you can extend your stay and book airport transfer.',
  },
];

async function main() {
  console.log('Seeding geo reference data...');
  for (const c of GEO_DATA) {
    const country = await prisma.country.upsert({
      where: { code: c.code },
      update: { name: c.name },
      create: { code: c.code, name: c.name },
    });

    for (const s of c.states) {
      const state = await prisma.state.upsert({
        where: { countryId_name: { countryId: country.id, name: s.name } },
        update: { code: s.code },
        create: { countryId: country.id, code: s.code, name: s.name },
      });

      for (const dName of s.districts) {
        await prisma.district.upsert({
          where: { stateId_name: { stateId: state.id, name: dName } },
          update: {},
          create: { stateId: state.id, name: dName },
        });
      }
    }
  }

  console.log('Seeding scenarios...');
  const existingScenarios = await prisma.scenario.count();
  if (existingScenarios === 0) {
    await prisma.scenario.createMany({ data: SCENARIOS });
  }

  console.log('Seed completed successfully.');
}

main()
  .catch((err) => {
    console.error('Seed failed:', err);
    process.exit(1);
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
