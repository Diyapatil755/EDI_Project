/**
 * Database Access & User Capacity Management CLI Utility
 * 
 * Manages authorized personnel and user limits for:
 * Firebase Project: attendance-demo-1317e
 * 
 * Usage:
 *   node manage-access.js list              - List all authorized employees and seat usage
 *   node manage-access.js set-cap <number>  - Set maximum allowed user capacity (e.g. 5, 10, 25)
 *   node manage-access.js add <id> <name> <email> <dept> <role> [phone]
 *   node manage-access.js seed              - Preload default authorized personnel into database
 */

const fs = require('fs');
const path = require('path');

const FIREBASE_API_KEY = "AIzaSyB3ugtSjVcwUAaXjsf53GE95cop5qN0H-Y";
const PROJECT_ID = "attendance-demo-1317e";

const DEFAULT_ROSTER = [
    {
        employeeId: "1251080283",
        email: "miheer.1251080283@vit.edu",
        fullName: "Miheer",
        department: "IoT & Embedded Systems Lab",
        role: "Project Owner / Lead Developer",
        phone: "+16505551234",
        uid: "11c1PiUU4nXjgOtz5mEF8GX01",
        isAuthorized: true,
        seatNumber: 1
    },
    {
        employeeId: "1251080030",
        email: "ronak.1251080030@vit.edu",
        fullName: "Ronak",
        department: "IoT & Embedded Systems Lab",
        role: "Core Systems Engineer",
        phone: "+919876543211",
        uid: "WNIXrxCExoUQyNlgePt3K4o7",
        isAuthorized: true,
        seatNumber: 2
    },
    {
        employeeId: "SLUSHGREEN18",
        email: "slushgreen18@gmail.com",
        fullName: "slushgreen18",
        department: "Systems & Security Administration",
        role: "System Administrator / QA",
        phone: "+919876543210",
        uid: "l3nzVzOsw9haLZrxx8lzMKhO",
        isAuthorized: true,
        seatNumber: 3
    }
];

const LOCAL_STORE_FILE = path.join(__dirname, 'authorized_directory.json');

function loadDirectory() {
    if (fs.existsSync(LOCAL_STORE_FILE)) {
        try {
            return JSON.parse(fs.readFileSync(LOCAL_STORE_FILE, 'utf8'));
        } catch (e) {}
    }
    const initial = {
        maxCapacity: 5,
        organization: "VIT Pune Labs",
        employees: DEFAULT_ROSTER
    };
    saveDirectory(initial);
    return initial;
}

function saveDirectory(data) {
    fs.writeFileSync(LOCAL_STORE_FILE, JSON.stringify(data, null, 2), 'utf8');
}

async function handleCommand() {
    const args = process.argv.slice(2);
    const cmd = args[0] ? args[0].toLowerCase() : 'list';
    const store = loadDirectory();

    console.log(`\n================================================================`);
    console.log(`   VIT PUNE SMART ATTENDANCE - DATABASE ACCESS MANAGER`);
    console.log(`   Firebase Database: ${PROJECT_ID}`);
    console.log(`================================================================\n`);

    switch (cmd) {
        case 'list': {
            console.log(`Capacity Limit ("Certain Amount of People"): ${store.maxCapacity} Seats`);
            console.log(`Active Authorized Personnel: ${store.employees.length} of ${store.maxCapacity}\n`);
            console.log(`----------------------------------------------------------------`);
            console.log(`Seat | Employee ID | Full Name        | Email                | Status`);
            console.log(`----------------------------------------------------------------`);
            store.employees.forEach((emp, idx) => {
                const seat = String(emp.seatNumber || idx + 1).padEnd(4);
                const id = String(emp.employeeId).padEnd(12);
                const name = String(emp.fullName).padEnd(16).slice(0, 16);
                const email = String(emp.email).padEnd(21);
                const status = (emp.isAuthorized !== false) ? 'ACTIVE' : 'REVOKED';
                console.log(`${seat} | ${id} | ${name} | ${email} | ${status}`);
            });
            console.log(`----------------------------------------------------------------\n`);
            break;
        }

        case 'set-cap': {
            const newCap = parseInt(args[1], 10);
            if (!newCap || newCap < 1) {
                console.error("Error: Please provide a positive number for capacity (e.g. node manage-access.js set-cap 10)");
                process.exit(1);
            }
            store.maxCapacity = newCap;
            saveDirectory(store);
            console.log(`Success: Organization capacity updated to ${newCap} authorized users.`);
            break;
        }

        case 'add': {
            const id = (args[1] || "").toUpperCase();
            const name = args[2] || "";
            const email = (args[3] || "").toLowerCase();
            const dept = args[4] || "Engineering";
            const role = args[5] || "Staff";
            const phone = args[6] || "+919876543210";

            if (!id || !name || !email) {
                console.error("Error: Missing parameters.");
                console.log("Usage: node manage-access.js add <ID> <Name> <Email> <Dept> <Role> [Phone]");
                console.log("Example: node manage-access.js add EMP-0422 \"Neha Sen\" neha.sen@vit.edu \"AI Lab\" \"Researcher\"");
                process.exit(1);
            }

            const existingIndex = store.employees.findIndex(e => e.employeeId === id || e.email === email);
            if (existingIndex !== -1) {
                console.log(`Updating existing entry for ${id}...`);
                store.employees[existingIndex] = {
                    ...store.employees[existingIndex],
                    fullName: name,
                    email,
                    department: dept,
                    role,
                    phone,
                    isAuthorized: true
                };
            } else {
                if (store.employees.length >= store.maxCapacity) {
                    console.warn(`\nWarning: Total users (${store.employees.length + 1}) will exceed current seat cap (${store.maxCapacity}).`);
                    console.warn(`Consider expanding capacity with: node manage-access.js set-cap ${store.employees.length + 1}\n`);
                }
                store.employees.push({
                    employeeId: id,
                    fullName: name,
                    email,
                    department: dept,
                    role,
                    phone,
                    isAuthorized: true,
                    seatNumber: store.employees.length + 1
                });
            }
            saveDirectory(store);
            console.log(`Success: Added ${name} (${id}) to authorized database roster.`);
            break;
        }

        case 'revoke': {
            const id = (args[1] || "").toUpperCase();
            const match = store.employees.find(e => e.employeeId === id || e.email.toUpperCase() === id);
            if (!match) {
                console.error(`Error: Employee ${id} not found in roster.`);
                process.exit(1);
            }
            match.isAuthorized = false;
            saveDirectory(store);
            console.log(`Success: Revoked database access for ${match.fullName} (${match.employeeId}).`);
            break;
        }

        case 'seed': {
            store.employees = DEFAULT_ROSTER;
            store.maxCapacity = 5;
            saveDirectory(store);
            console.log("Success: Reset to default 5 pre-approved staff members.");
            break;
        }

        default: {
            console.log("Unknown command:", cmd);
            console.log("Available commands: list, set-cap, add, revoke, seed");
        }
    }
}

handleCommand();
